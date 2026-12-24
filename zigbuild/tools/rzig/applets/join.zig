//! join: join the lines of two sorted files on a common field (POSIX.1-2024
//! join, with GNU's --header, --check-order and -z).
//!
//! `join [OPTION]... FILE1 FILE2` (`-` is stdin for one of them). Both
//! files must be sorted on the join field, as bytes (as `sort` leaves them;
//! with -i, ignoring case).
//!
//! Options: -1 F / -2 F (the join field of each file, default 1), -j F
//! (both), -t C (fields are separated by exactly the byte C, empty fields
//! count; -t '' makes the whole line one field; by default blanks separate
//! fields, runs of them are one, leading ones are ignored, output fields
//! are separated by one space), -a N (also print the lines of file N that
//! have no partner), -v N (print only those), -e STR (STR for every empty
//! or missing output field), -o LIST (output fields: 0 for the join field,
//! M.F for field F of file M, comma or blank separated, once only; `auto` takes all
//! the fields of the first line of each file), -i (ignore case),
//! --check-order (report a line out of order and stop, always),
//! --nocheck-order (never report), --header (the first line of each file
//! is a header, joined as is), -z (lines end in NUL).
//!
//! Output: the join field, the other fields of the line from FILE1, then
//! of the line from FILE2; every pair of lines with equal join fields.
//! Without --check-order or --nocheck-order, a line out of order is
//! reported (`join: FILE:LINE: is not sorted: TEXT`, then at the end
//! `input is not in sorted order`, status 1) once a line without a partner
//! has been seen, as the reference does. With -i the join field printed
//! for a group of equal lines is the first line's.
const std = @import("std");
const Io = std.Io;
const mem = std.mem;
const Order = std.math.Order;
const applet = @import("applet.zig");
const opts = @import("opts.zig");

const Check = enum { default, enabled, disabled };

const OutItem = struct { file: u8, field: usize };

const Join = struct {
    ctx: *applet.Ctx,
    tab: ?[]const u8 = null,
    f1: usize = 0,
    f2: usize = 0,
    icase: bool = false,
    empty: []const u8 = "",
    have_e: bool = false,
    format: ?[]const OutItem = null,
    auto: bool = false,
    check: Check = .default,
    term: u8 = '\n',
    seen_unpairable: bool = false,
    any_warning: bool = false,
    aborted: bool = false,

    fn fields(j: *Join, line: []const u8) ![]const []const u8 {
        var out: std.ArrayList([]const u8) = .empty;
        if (j.tab) |t| {
            if (t.len == 0) {
                try out.append(j.ctx.arena, line);
            } else {
                var it = mem.splitScalar(u8, line, t[0]);
                while (it.next()) |f| try out.append(j.ctx.arena, f);
            }
        } else {
            var i: usize = 0;
            while (i < line.len and j.blank(line[i])) i += 1;
            while (i < line.len) {
                const s = i;
                while (i < line.len and !j.blank(line[i])) i += 1;
                try out.append(j.ctx.arena, line[s..i]);
                if (i == line.len) break;
                while (i < line.len and j.blank(line[i])) i += 1;
                // blanks at the end leave one empty field, as the reference
                if (i == line.len) try out.append(j.ctx.arena, "");
            }
        }
        return out.items;
    }

    /// Blanks separate fields; with -z a newline inside a line does too.
    fn blank(j: *const Join, c: u8) bool {
        return isBlank(c) or (j.term == 0 and c == '\n');
    }

    fn cmpKey(j: *const Join, a: []const u8, b: []const u8) Order {
        if (!j.icase) return mem.order(u8, a, b);
        const n = @min(a.len, b.len);
        for (a[0..n], b[0..n]) |x, y| {
            const ux = std.ascii.toUpper(x);
            const uy = std.ascii.toUpper(y);
            if (ux != uy) return std.math.order(ux, uy);
        }
        return std.math.order(a.len, b.len);
    }
};

fn isBlank(c: u8) bool {
    return c == ' ' or c == '\t';
}

const Row = struct {
    text: []const u8,
    fields: []const []const u8,
    lineno: usize,
};

const Side = struct {
    name: []const u8,
    lines: []const []const u8,
    pos: usize = 0,
    prev_key: ?[]const u8 = null,
    warned: bool = false,
    which: usize,
    field: usize,
};

/// The key of a row: its join field, empty when the line has fewer fields.
fn keyOf(r: Row, field: usize) []const u8 {
    return if (field < r.fields.len) r.fields[field] else "";
}

fn nextRow(j: *Join, s: *Side) !?Row {
    if (s.pos >= s.lines.len) return null;
    const text = s.lines[s.pos];
    s.pos += 1;
    const r: Row = .{ .text = text, .fields = try j.fields(text), .lineno = s.pos };
    const k = keyOf(r, s.field);
    if (s.prev_key) |pk| {
        const enabled = j.check == .enabled or (j.check == .default and j.seen_unpairable);
        if (enabled and !s.warned and j.cmpKey(pk, k) == .gt) {
            s.warned = true;
            j.any_warning = true;
            j.ctx.warn("{s}:{d}: is not sorted: {s}", .{ s.name, r.lineno, text });
            if (j.check == .enabled) j.aborted = true;
        }
    }
    s.prev_key = k;
    return r;
}

fn splitLines(arena: mem.Allocator, data: []const u8, term: u8) ![]const []const u8 {
    var out: std.ArrayList([]const u8) = .empty;
    var rest = data;
    while (rest.len > 0) {
        if (mem.indexOfScalar(u8, rest, term)) |i| {
            try out.append(arena, rest[0..i]);
            rest = rest[i + 1 ..];
        } else {
            try out.append(arena, rest);
            break;
        }
    }
    return out.items;
}

/// One output field: EMPTY when it is empty (or missing) and -e was given.
fn put(j: *Join, w: *Io.Writer, first: *bool, text: []const u8) !void {
    if (!first.*) try w.writeAll(if (j.tab) |t| t else " ");
    first.* = false;
    try w.writeAll(if (text.len == 0 and j.have_e) j.empty else text);
}

fn printPair(j: *Join, a: ?Row, b: ?Row, key_in: ?[]const u8) !void {
    const w = j.ctx.out;
    var first = true;
    const key: []const u8 = key_in orelse if (a) |r| keyOf(r, j.f1) else keyOf(b.?, j.f2);
    if (j.format) |fmt| {
        for (fmt) |item| {
            if (item.field == std.math.maxInt(usize)) {
                try put(j, w, &first, key);
                continue;
            }
            const row = if (item.file == 1) a else b;
            const text: []const u8 = if (row) |r| (if (item.field < r.fields.len) r.fields[item.field] else "") else "";
            try put(j, w, &first, text);
        }
    } else {
        try put(j, w, &first, key);
        if (a) |r| for (r.fields, 0..) |f, i| if (i != j.f1) try put(j, w, &first, f);
        if (b) |r| for (r.fields, 0..) |f, i| if (i != j.f2) try put(j, w, &first, f);
    }
    try w.writeByte(j.term);
}

fn parseField(text: []const u8) ?usize {
    const v = std.fmt.parseInt(usize, text, 10) catch return null;
    return if (v == 0) null else v;
}

fn parseFormat(ctx: *applet.Ctx, text: []const u8, out: *std.ArrayList(OutItem)) ?u8 {
    var it = mem.tokenizeAny(u8, text, ", \t");
    while (it.next()) |tok| {
        if (mem.eql(u8, tok, "0")) {
            out.append(ctx.arena, .{ .file = 1, .field = std.math.maxInt(usize) }) catch return 1;
            continue;
        }
        const dot = mem.indexOfScalar(u8, tok, '.') orelse {
            return ctx.fail("invalid field specifier: '{s}'", .{tok});
        };
        const file: u8 = if (mem.eql(u8, tok[0..dot], "1")) 1 else if (mem.eql(u8, tok[0..dot], "2")) 2 else return ctx.fail("invalid file number in field spec: '{s}'", .{tok});
        const f = parseField(tok[dot + 1 ..]) orelse return ctx.fail("invalid field number in field spec: '{s}'", .{tok});
        out.append(ctx.arena, .{ .file = file, .field = f - 1 }) catch return 1;
    }
    return null;
}

pub fn run(ctx: *applet.Ctx, args: []const []const u8) anyerror!u8 {
    const longs = [_]opts.Long{
        .{ .name = "ignore-case", .short = 'i' },
        .{ .name = "check-order", .short = 'C' },
        .{ .name = "nocheck-order", .short = 'N' },
        .{ .name = "header", .short = 'H' },
        .{ .name = "zero-terminated", .short = 'z' },
    };
    var p: opts.Parser = .{ .args = args, .shorts = "1:2:j:a:v:e:o:t:iz", .longs = &longs, .permute = true };
    var j: Join = .{ .ctx = ctx };
    var print1 = false;
    var print2 = false;
    var only1 = false;
    var only2 = false;
    var header = false;
    var fmt_items: std.ArrayList(OutItem) = .empty;
    var have_format = false;
    while (p.next(ctx.arena) catch |e| return p.report(ctx, e)) |o| switch (o.short) {
        '1' => j.f1 = (parseField(o.arg.?) orelse return ctx.fail("invalid field number: '{s}'", .{o.arg.?})) - 1,
        '2' => j.f2 = (parseField(o.arg.?) orelse return ctx.fail("invalid field number: '{s}'", .{o.arg.?})) - 1,
        'j' => {
            const f = (parseField(o.arg.?) orelse return ctx.fail("invalid field number: '{s}'", .{o.arg.?})) - 1;
            j.f1 = f;
            j.f2 = f;
        },
        'a', 'v' => {
            const a = o.arg.?;
            const n: u8 = if (mem.eql(u8, a, "1")) 1 else if (mem.eql(u8, a, "2")) 2 else return ctx.fail("invalid file number: '{s}'", .{a});
            if (o.short == 'a') {
                if (n == 1) print1 = true else print2 = true;
            } else {
                if (n == 1) only1 = true else only2 = true;
            }
        },
        'e' => {
            j.empty = o.arg.?;
            j.have_e = true;
        },
        'o' => {
            // The reference refuses a second -o; so does this.
            if (have_format) return ctx.fail("option -o given more than once", .{});
            have_format = true;
            j.auto = false;
            if (mem.eql(u8, o.arg.?, "auto")) {
                j.auto = true;
            } else {
                if (parseFormat(ctx, o.arg.?, &fmt_items)) |st| return st;
                if (fmt_items.items.len == 0) return ctx.fail("invalid field specifier: '{s}'", .{o.arg.?});
            }
        },
        't' => {
            const a = o.arg.?;
            if (a.len > 1) return ctx.fail("multi-character tab '{s}'", .{a});
            j.tab = a;
        },
        'i' => j.icase = true,
        'C' => j.check = .enabled,
        'N' => j.check = .disabled,
        'H' => header = true,
        'z' => j.term = 0,
        else => unreachable,
    };
    const operands = p.rest();
    if (operands.len < 2) return ctx.usage("missing operand{s}", .{if (operands.len == 1) " after the first file" else ""});
    if (operands.len > 2) return ctx.usage("extra operand '{s}'", .{operands[2]});
    if (mem.eql(u8, operands[0], "-") and mem.eql(u8, operands[1], "-")) return ctx.fail("both files cannot be standard input", .{});
    const paired = !(only1 or only2);
    print1 = print1 or only1;
    print2 = print2 or only2;

    var sides: [2]Side = undefined;
    for (operands, 0..) |name, k| {
        const data = ctx.readAll(name) catch |err| return ctx.fail("{s}: {s}", .{ name, applet.errText(err) });
        sides[k] = .{ .name = name, .lines = try splitLines(ctx.arena, data, j.term), .which = k, .field = if (k == 0) j.f1 else j.f2 };
    }

    // The header lines go first, as a pair.
    if (header) {
        const h1 = try nextRow(&j, &sides[0]);
        const h2 = try nextRow(&j, &sides[1]);
        if (h1 != null or h2 != null) try printPair(&j, h1, h2, null);
        sides[0].prev_key = null;
        sides[1].prev_key = null;
    }

    var r1 = try nextRow(&j, &sides[0]);
    var r2 = try nextRow(&j, &sides[1]);
    if (j.auto) {
        var items: std.ArrayList(OutItem) = .empty;
        try items.append(ctx.arena, .{ .file = 1, .field = std.math.maxInt(usize) });
        if (r1) |r| for (0..r.fields.len) |i| if (i != j.f1) try items.append(ctx.arena, .{ .file = 1, .field = i });
        if (r2) |r| for (0..r.fields.len) |i| if (i != j.f2) try items.append(ctx.arena, .{ .file = 2, .field = i });
        fmt_items = items;
        have_format = true;
    }
    if (have_format) j.format = fmt_items.items;

    while (!j.aborted and r1 != null and r2 != null) {
        const c = j.cmpKey(keyOf(r1.?, j.f1), keyOf(r2.?, j.f2));
        // The flag that makes order checks count is set after the next line is read.
        switch (c) {
            .lt => {
                if (print1) try printPair(&j, r1, null, null);
                r1 = try nextRow(&j, &sides[0]);
                j.seen_unpairable = true;
            },
            .gt => {
                if (print2) try printPair(&j, null, r2, null);
                r2 = try nextRow(&j, &sides[1]);
                j.seen_unpairable = true;
            },
            .eq => {
                const first1 = r1.?;
                const key = keyOf(first1, j.f1);
                var g1: std.ArrayList(Row) = .empty;
                var g2: std.ArrayList(Row) = .empty;
                try g1.append(ctx.arena, first1);
                try g2.append(ctx.arena, r2.?);
                while (true) {
                    r1 = try nextRow(&j, &sides[0]);
                    if (r1 == null or j.cmpKey(keyOf(r1.?, j.f1), key) != .eq) break;
                    try g1.append(ctx.arena, r1.?);
                }
                while (true) {
                    r2 = try nextRow(&j, &sides[1]);
                    if (r2 == null or j.cmpKey(keyOf(r2.?, j.f2), key) != .eq) break;
                    try g2.append(ctx.arena, r2.?);
                }
                if (j.aborted) break;
                if (paired) for (g1.items) |a| for (g2.items) |b| try printPair(&j, a, b, key);
            },
        }
    }
    // What is left of one file is unpaired: printed when asked, and read
    // to the end (with the order checks as they stand) either way.
    while (!j.aborted and r1 != null) {
        if (print1) try printPair(&j, r1, null, null);
        r1 = try nextRow(&j, &sides[0]);
    }
    while (!j.aborted and r2 != null) {
        if (print2) try printPair(&j, null, r2, null);
        r2 = try nextRow(&j, &sides[1]);
    }
    if (j.aborted) return 1;
    if (j.any_warning) {
        ctx.warn("input is not in sorted order", .{});
        return 1;
    }
    return 0;
}

test "join's cases" {
    try @import("casetest.zig").run(@embedFile("testdata/join.cases"), &run);
}
