//! uniq: report or filter adjacent repeated lines (POSIX.1-2024 uniq, with
//! GNU's -D, -i, -w, -z and --group).
//!
//! Options (also after the operands): -c (count before each line, `%7d `), -d (one copy of each
//! repeated line), -D / --all-repeated[=none|prepend|separate] (every copy of
//! the repeated lines), -u (only lines that are not repeated), -i (ignore
//! ASCII case), -f N (skip N fields; a field is blanks then non-blanks),
//! -s N (then skip N bytes), -w N (compare at most N bytes), -z (lines end
//! in NUL), --group[=separate|prepend|append|both] (every line, groups
//! delimited by an empty line), and the obsolete -N for -f N. Long names:
//! --count --repeated --unique --ignore-case --skip-fields --skip-chars
//! --check-chars --zero-terminated.
//!
//! Operands: [INPUT [OUTPUT]]; `-` or none is stdin, none is stdout. -D or
//! --group with -c, and --group with -d, -u or -D, are exit status 1 as the
//! reference; -D together with -u is exit 2: not implemented (the tools
//! differ on it).
//! Offsets and counts are bytes, the comparison is the C locale.
const std = @import("std");
const Io = std.Io;
const mem = std.mem;
const applet = @import("applet.zig");
const opts = @import("opts.zig");

const Delimit = enum { none, prepend, separate, append, both };

const Settings = struct {
    skip_fields: usize = 0,
    skip_chars: usize = 0,
    check_chars: usize = std.math.maxInt(usize),
    icase: bool = false,
};

fn isBlank(c: u8) bool {
    return c == ' ' or c == '\t';
}

/// The part of `line` that is compared.
fn key(s: Settings, line: []const u8) []const u8 {
    var i: usize = 0;
    var f: usize = 0;
    while (f < s.skip_fields and i < line.len) : (f += 1) {
        while (i < line.len and isBlank(line[i])) i += 1;
        while (i < line.len and !isBlank(line[i])) i += 1;
    }
    i = @min(line.len, i +| s.skip_chars);
    const rest = line[i..];
    return rest[0..@min(rest.len, s.check_chars)];
}

fn same(s: Settings, a: []const u8, b: []const u8) bool {
    const ka = key(s, a);
    const kb = key(s, b);
    if (s.icase) return std.ascii.eqlIgnoreCase(ka, kb);
    return mem.eql(u8, ka, kb);
}

/// A count as a non-negative decimal; a value too large for usize is the
/// largest (as the reference). Null for anything else.
fn number(text: []const u8) ?usize {
    if (text.len == 0) return null;
    var v: usize = 0;
    for (text) |c| {
        if (c < '0' or c > '9') return null;
        v = std.math.mul(usize, v, 10) catch return std.math.maxInt(usize);
        v = std.math.add(usize, v, c - '0') catch return std.math.maxInt(usize);
    }
    return v;
}

fn parseDelimit(text: []const u8, group: bool) ?Delimit {
    const Pair = struct { []const u8, Delimit };
    const names: []const Pair = if (group)
        &.{ .{ "separate", .separate }, .{ "prepend", .prepend }, .{ "append", .append }, .{ "both", .both } }
    else
        &.{ .{ "none", .none }, .{ "separate", .separate }, .{ "prepend", .prepend } };
    var found: ?Delimit = null;
    for (names) |n| {
        if (mem.eql(u8, n[0], text)) return n[1];
        if (text.len > 0 and mem.startsWith(u8, n[0], text)) {
            if (found != null and found.? != n[1]) return null;
            found = n[1];
        }
    }
    return found;
}

/// The arguments with `-N` as `-f N`, and `--all-repeated=M` and `--group=M`
/// as the bare option followed by a private marker word: the option parser
/// has no optional arguments.
fn rewrite(arena: mem.Allocator, args: []const []const u8, method: *?[]const u8, method_of: *u8) ![]const []const u8 {
    var out: std.ArrayList([]const u8) = .empty;
    var i: usize = 0;
    while (i < args.len) : (i += 1) {
        const a = args[i];
        if (mem.eql(u8, a, "--")) {
            try out.appendSlice(arena, args[i..]);
            break;
        }
        if (a.len > 1 and a[0] == '-' and a[1] != '-' and number(a[1..]) != null) {
            try out.append(arena, "-f");
            try out.append(arena, a[1..]);
            continue;
        }
        if (mem.startsWith(u8, a, "--")) {
            const eq = mem.indexOfScalar(u8, a, '=');
            const name = a[2 .. eq orelse a.len];
            const is_all = name.len >= 3 and mem.startsWith(u8, "all-repeated", name);
            const is_group = name.len >= 2 and mem.startsWith(u8, "group", name);
            if (is_all or is_group) {
                method_of.* = if (is_all) 'D' else 'g';
                if (eq) |e| method.* = a[e + 1 ..];
                try out.append(arena, if (is_all) "--all-repeated" else "--group");
                continue;
            }
        }
        try out.append(arena, a);
    }
    return out.items;
}

pub fn run(ctx: *applet.Ctx, args: []const []const u8) anyerror!u8 {
    var count = false;
    var only_dup = false;
    var only_uniq = false;
    var all_dup = false;
    var group = false;
    var term: u8 = '\n';
    var set: Settings = .{};
    var method: ?[]const u8 = null;
    var method_of: u8 = 0;
    const args2 = try rewrite(ctx.arena, args, &method, &method_of);
    const longs = [_]opts.Long{
        .{ .name = "count", .short = 'c' },
        .{ .name = "repeated", .short = 'd' },
        .{ .name = "all-repeated", .short = 'D' },
        .{ .name = "group", .short = 'G' },
        .{ .name = "unique", .short = 'u' },
        .{ .name = "ignore-case", .short = 'i' },
        .{ .name = "skip-fields", .arg = true, .short = 'f' },
        .{ .name = "skip-chars", .arg = true, .short = 's' },
        .{ .name = "check-chars", .arg = true, .short = 'w' },
        .{ .name = "zero-terminated", .short = 'z' },
    };
    var p: opts.Parser = .{ .args = args2, .shorts = "cdDuizf:s:w:", .longs = &longs, .permute = true };
    while (p.next(ctx.arena) catch |e| return p.report(ctx, e)) |o| switch (o.short) {
        'c' => count = true,
        'd' => only_dup = true,
        'D' => all_dup = true,
        'G' => group = true,
        'u' => only_uniq = true,
        'i' => set.icase = true,
        'z' => term = 0,
        'f' => set.skip_fields = number(o.arg.?) orelse return ctx.fail("{s}: invalid number of fields to skip", .{o.arg.?}),
        's' => set.skip_chars = number(o.arg.?) orelse return ctx.fail("{s}: invalid number of bytes to skip", .{o.arg.?}),
        'w' => set.check_chars = number(o.arg.?) orelse return ctx.fail("{s}: invalid number of bytes to compare", .{o.arg.?}),
        else => unreachable,
    };
    var delimit: Delimit = if (group) .separate else .none;
    if (method) |m| {
        delimit = parseDelimit(m, method_of == 'g') orelse
            return ctx.fail("invalid argument '{s}' for '{s}'", .{ m, if (method_of == 'g') "--group" else "--all-repeated" });
    }
    if (group and all_dup) return ctx.fail("--group and -D are mutually exclusive", .{});
    if ((group or all_dup) and count) return ctx.fail("printing all lines and counts together is meaningless", .{});
    if (group and (only_dup or only_uniq)) return ctx.fail("--group is mutually exclusive with -d and -u", .{});
    if (all_dup and only_uniq) return ctx.usage("-D with -u is not implemented", .{});
    const operands = p.rest();
    if (operands.len > 2) return ctx.fail("extra operand '{s}'", .{operands[2]});

    const data = ctx.readAll(if (operands.len > 0) operands[0] else "-") catch |err|
        return ctx.fail("{s}: {s}", .{ if (operands.len > 0) operands[0] else "-", applet.errText(err) });
    var buf: Io.Writer.Allocating = .init(ctx.arena);
    const w: *Io.Writer = if (operands.len > 1 and !mem.eql(u8, operands[1], "-")) &buf.writer else ctx.out;

    var lines: std.ArrayList([]const u8) = .empty;
    var it = mem.splitScalar(u8, data, term);
    while (it.next()) |l| lines.append(ctx.arena, l) catch return error.OutOfMemory;
    // splitScalar gives a last empty piece after the final terminator.
    if (lines.items.len > 0 and lines.items[lines.items.len - 1].len == 0 and (data.len == 0 or data[data.len - 1] == term)) _ = lines.pop();

    var first_group = true;
    var i: usize = 0;
    while (i < lines.items.len) {
        var j = i + 1;
        while (j < lines.items.len and same(set, lines.items[i], lines.items[j])) j += 1;
        const n = j - i;
        if (group) {
            if (delimit == .prepend or delimit == .both or (delimit == .separate and !first_group)) try w.writeByte(term);
            for (lines.items[i..j]) |l| try emit(w, l, term);
            if (delimit == .append) try w.writeByte(term);
            first_group = false;
        } else if (all_dup) {
            if (n > 1) {
                if (delimit == .prepend or (delimit == .separate and !first_group)) try w.writeByte(term);
                for (lines.items[i..j]) |l| try emit(w, l, term);
                first_group = false;
            }
        } else {
            const show = if (only_dup and only_uniq) false else if (only_dup) n > 1 else if (only_uniq) n == 1 else true;
            if (show) {
                if (count) try w.print("{d:>7} ", .{n});
                try emit(w, lines.items[i], term);
            }
        }
        i = j;
    }
    if (group and delimit == .both and lines.items.len > 0) try w.writeByte(term);
    if (w == &buf.writer) {
        ctx.cwd.writeFile(ctx.io, .{ .sub_path = operands[1], .data = buf.written() }) catch |err|
            return ctx.fail("{s}: {s}", .{ operands[1], applet.errText(err) });
    }
    return 0;
}

fn emit(w: *Io.Writer, line: []const u8, term: u8) !void {
    try w.writeAll(line);
    try w.writeByte(term);
}

test "uniq's cases" {
    try @import("casetest.zig").run(@embedFile("testdata/uniq.cases"), &run);
}
