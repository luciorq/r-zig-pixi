//! tr: translate, squeeze and delete bytes of stdin (POSIX.1-2024 tr, with
//! GNU's -t and -C). Options: -c and -C (the complement of SET1, in
//! ascending byte order), -d (delete the bytes of SET1), -s (squeeze runs
//! of one byte that is in the last set to a single byte), -t (cut SET1
//! down to the length of SET2 instead of padding SET2 with its last
//! byte), --complement, --delete, --squeeze-repeats, --truncate-set1.
//!
//! A set is: bytes; escapes \a \b \f \n \r \t \v \\ and \NNN (one to three
//! octal digits; a backslash before any other byte is that byte); ranges
//! a-z; classes [:alnum:] [:alpha:] [:blank:] [:cntrl:] [:digit:]
//! [:graph:] [:lower:] [:print:] [:punct:] [:space:] [:upper:] [:xdigit:]
//! (the C locale's); equivalence classes [=c=] (the byte itself); and
//! repeats [c*n] (n times; n in octal when it starts with 0) and [c*] (as
//! often as SET2 needs), which only SET2 may hold, [c*] once. A `[` that
//! begins none of these is a plain byte. When translating, the only
//! classes in SET2 are [:upper:] and [:lower:], and each stands where a
//! class of SET1 stands. Bytes, not characters: the C locale.
//!
//! Operands: SET1 SET2 to translate; SET1 to delete (-d) or to squeeze
//! (-s); SET1 SET2 for -d with -s (delete SET1, squeeze SET2). A missing
//! operand is exit status 2, an extra operand and a bad set are 1.
const std = @import("std");
const applet = @import("applet.zig");
const opts = @import("opts.zig");
const t1io = @import("t1io.zig");

const longs = [_]opts.Long{
    .{ .name = "complement", .short = 'c' },
    .{ .name = "delete", .short = 'd' },
    .{ .name = "squeeze-repeats", .short = 's' },
    .{ .name = "truncate-set1", .short = 't' },
};

const Class = enum { alnum, alpha, blank, cntrl, digit, graph, lower, print, punct, space, upper, xdigit };

fn inClass(c: Class, b: u8) bool {
    return switch (c) {
        .alnum => std.ascii.isAlphanumeric(b),
        .alpha => std.ascii.isAlphabetic(b),
        .blank => b == ' ' or b == '\t',
        .cntrl => b < 0x20 or b == 0x7f,
        .digit => b >= '0' and b <= '9',
        .graph => b > 0x20 and b < 0x7f,
        .lower => b >= 'a' and b <= 'z',
        .print => b >= 0x20 and b < 0x7f,
        .punct => b > 0x20 and b < 0x7f and !std.ascii.isAlphanumeric(b),
        .space => b == ' ' or (b >= 9 and b <= 13),
        .upper => b >= 'A' and b <= 'Z',
        .xdigit => std.ascii.isHex(b),
    };
}

fn classLen(c: Class) usize {
    var n: usize = 0;
    for (0..256) |b| {
        if (inClass(c, @intCast(b))) n += 1;
    }
    return n;
}

const Item = union(enum) {
    byte: u8,
    range: [2]u8,
    class: Class,
    /// n == 0: as many as the other set needs.
    repeat: struct { c: u8, n: u64 },
};

/// Everything a set can hold is far less than this; a repeat count past it
/// is a mistake.
const max_len = 1 << 26;

const Parser = struct {
    ctx: *applet.Ctx,
    s: []const u8,
    i: usize = 0,
    items: std.ArrayList(Item) = .empty,

    /// One byte, an escape undone.
    fn char(p: *Parser) u8 {
        const s = p.s;
        const c = s[p.i];
        p.i += 1;
        if (c != '\\') return c;
        if (p.i >= s.len) {
            p.ctx.warn("warning: an unescaped backslash at end of string is not portable", .{});
            return '\\';
        }
        const e = s[p.i];
        p.i += 1;
        switch (e) {
            'a' => return 7,
            'b' => return 8,
            'f' => return 12,
            'n' => return 10,
            'r' => return 13,
            't' => return 9,
            'v' => return 11,
            '0'...'7' => {
                var v: u32 = e - '0';
                var k: usize = 1;
                while (k < 3 and p.i < s.len and s[p.i] >= '0' and s[p.i] <= '7') : (k += 1) {
                    const next = v * 8 + (s[p.i] - '0');
                    if (next > 255) {
                        p.ctx.warn("warning: the ambiguous octal escape \\{s} is being interpreted as the 2-byte sequence \\0{s}, {c}", .{ s[p.i - 2 .. p.i + 1], s[p.i - 2 .. p.i], s[p.i] });
                        break;
                    }
                    v = next;
                    p.i += 1;
                }
                return @intCast(v);
            },
            else => return e,
        }
    }

    fn parse(p: *Parser) !bool {
        const s = p.s;
        while (p.i < s.len) {
            if (s[p.i] == '[' and p.i + 1 < s.len) {
                const at = p.i;
                switch (s[at + 1]) {
                    ':' => if (std.mem.indexOf(u8, s[at + 2 ..], ":]")) |e| {
                        const name = s[at + 2 .. at + 2 + e];
                        const cls = std.meta.stringToEnum(Class, name) orelse {
                            _ = p.ctx.fail("invalid character class '{s}'", .{name});
                            return false;
                        };
                        try p.items.append(p.ctx.arena, .{ .class = cls });
                        p.i = at + 2 + e + 2;
                        continue;
                    },
                    '=' => if (std.mem.indexOf(u8, s[at + 2 ..], "=]")) |e| {
                        const inner = s[at + 2 .. at + 2 + e];
                        if (inner.len == 0) {
                            _ = p.ctx.fail("missing equivalence class character '{s}'", .{s[at .. at + 4]});
                            return false;
                        }
                        var q: Parser = .{ .ctx = p.ctx, .s = inner };
                        const c = q.char();
                        if (q.i != inner.len) {
                            _ = p.ctx.fail("{s}: equivalence class operand must be a single character", .{inner});
                            return false;
                        }
                        try p.items.append(p.ctx.arena, .{ .byte = c });
                        p.i = at + 2 + e + 2;
                        continue;
                    },
                    else => {
                        // [c*n] or [c*]
                        var q: Parser = .{ .ctx = p.ctx, .s = s, .i = at + 1 };
                        const c = q.char();
                        if (q.i < s.len and s[q.i] == '*') {
                            if (std.mem.indexOfScalarPos(u8, s, q.i + 1, ']')) |close| {
                                const text = s[q.i + 1 .. close];
                                var n: u64 = 0;
                                if (text.len != 0) {
                                    const base: u8 = if (text[0] == '0') 8 else 10;
                                    n = std.fmt.parseInt(u64, text, base) catch {
                                        _ = p.ctx.fail("invalid repeat count '{s}' in [c*n] construct", .{text});
                                        return false;
                                    };
                                    if (n > max_len) {
                                        _ = p.ctx.fail("the repeat count '{s}' is too large", .{text});
                                        return false;
                                    }
                                }
                                try p.items.append(p.ctx.arena, .{ .repeat = .{ .c = c, .n = n } });
                                p.i = close + 1;
                                continue;
                            }
                        }
                    },
                }
            }
            const c1 = p.char();
            if (p.i + 1 < s.len and s[p.i] == '-') {
                p.i += 1;
                const c2 = p.char();
                if (c2 < c1) {
                    _ = p.ctx.fail("range-endpoints of '{s}' are in reverse collating sequence order", .{s[p.i - 3 .. p.i]});
                    return false;
                }
                try p.items.append(p.ctx.arena, .{ .range = .{ c1, c2 } });
                continue;
            }
            try p.items.append(p.ctx.arena, .{ .byte = c1 });
        }
        return true;
    }
};

fn itemLen(it: Item) usize {
    return switch (it) {
        .byte => 1,
        .range => |r| @as(usize, r[1]) - r[0] + 1,
        .class => |c| classLen(c),
        .repeat => |r| @intCast(r.n),
    };
}

fn fixedLen(items: []const Item) usize {
    var n: usize = 0;
    for (items) |it| n += itemLen(it);
    return n;
}

fn infinites(items: []const Item) usize {
    var n: usize = 0;
    for (items) |it| switch (it) {
        .repeat => |r| if (r.n == 0) {
            n += 1;
        },
        else => {},
    };
    return n;
}

/// The bytes of a set; a [c*] gets as many as are missing to `fill_to`.
fn expand(arena: std.mem.Allocator, items: []const Item, fill_to: usize) ![]u8 {
    const fixed = fixedLen(items);
    const fill = if (fill_to > fixed) fill_to - fixed else 0;
    var out: std.ArrayList(u8) = .empty;
    for (items) |it| switch (it) {
        .byte => |b| try out.append(arena, b),
        .range => |r| {
            var b: u16 = r[0];
            while (b <= r[1]) : (b += 1) try out.append(arena, @intCast(b));
        },
        .class => |c| for (0..256) |b| {
            if (inClass(c, @intCast(b))) try out.append(arena, @intCast(b));
        },
        .repeat => |r| try out.appendNTimes(arena, r.c, if (r.n == 0) fill else @intCast(r.n)),
    };
    return out.items;
}

/// Where the [:upper:] and [:lower:] of a set start in its expansion.
fn caseClassStarts(arena: std.mem.Allocator, items: []const Item, fill_to: usize) ![]usize {
    const fixed = fixedLen(items);
    const fill = if (fill_to > fixed) fill_to - fixed else 0;
    var starts: std.ArrayList(usize) = .empty;
    var pos: usize = 0;
    for (items) |it| {
        switch (it) {
            .class => |c| if (c == .upper or c == .lower) try starts.append(arena, pos),
            else => {},
        }
        pos += switch (it) {
            .repeat => |r| if (r.n == 0) fill else itemLen(it),
            else => itemLen(it),
        };
    }
    return starts.items;
}

fn parseSet(ctx: *applet.Ctx, s: []const u8) !?[]const Item {
    var p: Parser = .{ .ctx = ctx, .s = s };
    if (!try p.parse()) return null;
    return p.items.items;
}

pub fn run(ctx: *applet.Ctx, args: []const []const u8) anyerror!u8 {
    var p: opts.Parser = .{ .args = args, .shorts = "cCdst", .longs = &longs, .permute = true };
    var complement = false;
    var delete = false;
    var squeeze = false;
    var trunc = false;
    while (p.next(ctx.arena) catch |e| return p.report(ctx, e)) |o| switch (o.short) {
        'c', 'C' => complement = true,
        'd' => delete = true,
        's' => squeeze = true,
        't' => trunc = true,
        else => unreachable,
    };
    const sets = p.rest();
    if (sets.len == 0) return ctx.usage("missing operand", .{});
    if (delete and !squeeze) {
        if (sets.len > 1) return ctx.fail("extra operand '{s}': only one string may be given when deleting without squeezing repeats", .{sets[1]});
    } else if (delete and squeeze) {
        if (sets.len < 2) return ctx.usage("missing operand after '{s}': two strings must be given when both deleting and squeezing repeats", .{sets[0]});
        if (sets.len > 2) return ctx.fail("extra operand '{s}'", .{sets[2]});
    } else if (squeeze) {
        if (sets.len > 2) return ctx.fail("extra operand '{s}'", .{sets[2]});
    } else {
        if (sets.len < 2) return ctx.usage("missing operand after '{s}': two strings must be given when translating", .{sets[0]});
        if (sets.len > 2) return ctx.fail("extra operand '{s}'", .{sets[2]});
    }

    const items1 = (try parseSet(ctx, sets[0])) orelse return 1;
    if (infinites(items1) != 0) return ctx.fail("the [c*] repeat construct may not appear in string1", .{});
    var s1 = try expand(ctx.arena, items1, 0);
    if (complement) {
        var present: [256]bool = @splat(false);
        for (s1) |b| present[b] = true;
        var out: std.ArrayList(u8) = .empty;
        for (0..256) |b| {
            if (!present[b]) try out.append(ctx.arena, @intCast(b));
        }
        s1 = out.items;
    }

    var map: [256]u8 = undefined;
    for (&map, 0..) |*m, i| m.* = @intCast(i);
    var del: [256]bool = @splat(false);
    var sq: [256]bool = @splat(false);
    const translate = !delete and sets.len == 2;

    if (delete) for (s1) |b| {
        del[b] = true;
    };
    if (sets.len == 2) {
        const items2 = (try parseSet(ctx, sets[1])) orelse return 1;
        if (infinites(items2) > 1) return ctx.fail("only one [c*] repeat construct may appear in string2", .{});
        if (translate) {
            for (items2) |it| switch (it) {
                .class => |c| if (c != .upper and c != .lower) {
                    return ctx.fail("when translating, the only character classes that may appear in string2 are 'upper' and 'lower'", .{});
                },
                else => {},
            };
            const starts2 = try caseClassStarts(ctx.arena, items2, s1.len);
            if (starts2.len != 0) {
                const starts1 = if (complement) &[_]usize{} else try caseClassStarts(ctx.arena, items1, 0);
                for (starts2) |st| {
                    if (std.mem.indexOfScalar(usize, starts1, st) == null) {
                        return ctx.fail("when translating, every 'upper'/'lower' in string2 must be matched by an 'upper'/'lower' in the same position in string1", .{});
                    }
                }
            }
        }
        const s2 = try expand(ctx.arena, items2, if (translate) s1.len else 0);
        if (translate) {
            if (s1.len != 0 and s2.len == 0 and !trunc) return ctx.fail("when not truncating set1, string2 must be non-empty", .{});
            const n = if (trunc) @min(s1.len, s2.len) else s1.len;
            for (s1[0..n], 0..) |b, i| map[b] = if (i < s2.len) s2[i] else s2[s2.len - 1];
        }
        if (squeeze) for (s2) |b| {
            sq[b] = true;
        };
    } else if (squeeze) for (s1) |b| {
        sq[b] = true;
    };

    var buf: [4096]u8 = undefined;
    var n: usize = 0;
    var last: ?u8 = null;
    var stdin: t1io.Source = .{};
    try stdin.open(ctx, "-", try ctx.arena.alloc(u8, t1io.buf_size));
    while (t1io.chunk(stdin.r) catch return ctx.fail("read error", .{})) |b| {
        for (b) |c| {
            if (del[c]) continue;
            const o = map[c];
            if (squeeze and sq[o] and last != null and last.? == o) continue;
            last = o;
            buf[n] = o;
            n += 1;
            if (n == buf.len) {
                try ctx.out.writeAll(buf[0..n]);
                n = 0;
            }
        }
        stdin.r.toss(b.len);
    }
    if (n != 0) try ctx.out.writeAll(buf[0..n]);
    return 0;
}

test "tr's cases" {
    try @import("casetest.zig").run(@embedFile("testdata/tr.cases"), &run);
}
