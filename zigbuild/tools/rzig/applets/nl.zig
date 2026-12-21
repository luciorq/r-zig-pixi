//! nl: numbered lines (POSIX.1-2024 nl). Operands are concatenated (`-` and
//! no operand are stdin) and the numbering goes on across them. Options:
//! -b STYLE, -h STYLE, -f STYLE (which lines of the body, header and
//! footer sections to number: a all, t non-empty, n none; the default is t
//! for the body and n for the others), -n FORMAT (ln left, rn right, rz
//! right with zeros; default rn), -w N (the number's column width, default
//! 6), -s STRING (after the number, default TAB), -v N (the first number,
//! default 1), -i N (the increment, default 1), -l N (with -b a, number
//! only every Nth of a run of empty lines), -d CC (the section delimiter,
//! default `\:`; one byte means that byte and a colon), -p (do not start
//! again at each section), and the long forms --body-numbering,
//! --header-numbering, --footer-numbering, --number-format,
//! --number-width, --number-separator, --starting-line-number,
//! --line-increment, --join-blank-lines, --section-delimiter,
//! --no-renumber. A line of one delimiter is a footer start, of two a body
//! start, of three a header start; it is written as an empty line and the
//! numbering starts again (unless -p). A line that is not numbered gets
//! blanks as wide as the number and the separator. The style pBRE (number
//! the lines that match a regular expression) is not supported: exit
//! status 2. The last line gets its newline if it lacked it. A file that
//! cannot be read gets a message, the others are still read, and the exit
//! status is 1; so it is when a number would pass what 64 bits hold.
const std = @import("std");
const applet = @import("applet.zig");
const opts = @import("opts.zig");
const t1io = @import("t1io.zig");

const longs = [_]opts.Long{
    .{ .name = "body-numbering", .arg = true, .short = 'b' },
    .{ .name = "header-numbering", .arg = true, .short = 'h' },
    .{ .name = "footer-numbering", .arg = true, .short = 'f' },
    .{ .name = "section-delimiter", .arg = true, .short = 'd' },
    .{ .name = "line-increment", .arg = true, .short = 'i' },
    .{ .name = "join-blank-lines", .arg = true, .short = 'l' },
    .{ .name = "number-format", .arg = true, .short = 'n' },
    .{ .name = "no-renumber", .short = 'p' },
    .{ .name = "number-separator", .arg = true, .short = 's' },
    .{ .name = "starting-line-number", .arg = true, .short = 'v' },
    .{ .name = "number-width", .arg = true, .short = 'w' },
};

const Style = enum { all, nonempty, none };
const Format = enum { ln, rn, rz };

/// A style argument; null (with a message) when it is not one, and a
/// status when it is the unsupported pBRE.
fn parseStyle(ctx: *applet.Ctx, what: []const u8, s: []const u8) union(enum) { ok: Style, status: u8 } {
    if (std.mem.eql(u8, s, "a")) return .{ .ok = .all };
    if (std.mem.eql(u8, s, "t")) return .{ .ok = .nonempty };
    if (std.mem.eql(u8, s, "n")) return .{ .ok = .none };
    if (s.len > 0 and s[0] == 'p') return .{ .status = ctx.usage("{s} numbering by a regular expression (p{s}) is not supported", .{ what, s[1..] }) };
    return .{ .status = ctx.fail("invalid {s} numbering style: '{s}'", .{ what, s }) };
}

pub fn run(ctx: *applet.Ctx, args: []const []const u8) anyerror!u8 {
    var p: opts.Parser = .{ .args = args, .shorts = "b:h:f:d:i:l:n:ps:v:w:", .longs = &longs, .permute = true };
    var styles = [3]Style{ .none, .nonempty, .none }; // header, body, footer
    var format: Format = .rn;
    var width: usize = 6;
    var sep: []const u8 = "\t";
    var start: i64 = 1;
    var incr: i64 = 1;
    var join: u64 = 1;
    var renumber = true;
    var delim: []const u8 = "\\:";
    while (p.next(ctx.arena) catch |e| return p.report(ctx, e)) |o| switch (o.short) {
        'b', 'h', 'f' => {
            const slot: usize = switch (o.short) {
                'h' => 0,
                'b' => 1,
                else => 2,
            };
            const what = switch (o.short) {
                'h' => "header",
                'b' => "body",
                else => "footer",
            };
            switch (parseStyle(ctx, what, o.arg.?)) {
                .ok => |s| styles[slot] = s,
                .status => |st| return st,
            }
        },
        'd' => {
            const d = o.arg.?;
            if (d.len == 1) {
                delim = try std.fmt.allocPrint(ctx.arena, "{c}:", .{d[0]});
            } else if (d.len > 1) delim = d;
        },
        'i' => incr = std.fmt.parseInt(i64, o.arg.?, 10) catch return ctx.fail("invalid line number increment: '{s}'", .{o.arg.?}),
        'l' => join = std.fmt.parseInt(u64, o.arg.?, 10) catch return ctx.fail("invalid line number of blank lines: '{s}'", .{o.arg.?}),
        'n' => format = std.meta.stringToEnum(Format, o.arg.?) orelse return ctx.fail("invalid line numbering format: '{s}'", .{o.arg.?}),
        'p' => renumber = false,
        's' => sep = o.arg.?,
        'v' => start = std.fmt.parseInt(i64, o.arg.?, 10) catch return ctx.fail("invalid starting line number: '{s}'", .{o.arg.?}),
        'w' => {
            width = std.fmt.parseInt(usize, o.arg.?, 10) catch 0;
            if (width == 0) return ctx.fail("invalid line number field width: '{s}'", .{o.arg.?});
        },
        else => unreachable,
    };

    const operands: []const []const u8 = if (p.rest().len == 0) &.{"-"} else p.rest();
    const buf = try ctx.arena.alloc(u8, t1io.buf_size);
    var status: u8 = 0;
    var section: usize = 1; // 0 header, 1 body, 2 footer
    var lineno = start;
    var blanks: u64 = 0;
    for (operands) |name| {
        var src: t1io.Source = .{};
        src.open(ctx, name, buf) catch |err| {
            status = ctx.fail("{s}: {s}", .{ name, applet.errText(err) });
            continue;
        };
        defer src.close(ctx);
        var lines: t1io.Lines = .{ .r = src.r };
        while (lines.next(ctx.arena) catch |err| switch (err) {
            error.ReadFailed => {
                status = ctx.fail("{s}: {s}", .{ t1io.displayName(name), applet.errText(src.readError()) });
                break;
            },
            else => |e| return e,
        }) |line| {
            const text = line.text;
            if (delimiterOf(text, delim)) |which| {
                section = which;
                if (renumber) lineno = start;
                blanks = 0;
                try ctx.out.writeAll("\n");
                continue;
            }
            var numbered = switch (styles[section]) {
                .all => true,
                .nonempty => text.len != 0,
                .none => false,
            };
            if (text.len != 0) {
                blanks = 0;
            } else if (numbered and styles[section] == .all) {
                blanks += 1;
                if (blanks < join) numbered = false else blanks = 0;
            }
            if (numbered) {
                try writeNumber(ctx, lineno, format, width);
                try ctx.out.writeAll(sep);
                lineno = std.math.add(i64, lineno, incr) catch {
                    try ctx.out.writeAll(text);
                    try ctx.out.writeAll("\n");
                    return ctx.fail("line number overflow", .{});
                };
            } else {
                try ctx.out.splatByteAll(' ', width + sep.len);
            }
            try ctx.out.writeAll(text);
            try ctx.out.writeAll("\n");
        }
    }
    return status;
}

/// Which section a line starts, if it is a delimiter line: 0 header (three
/// delimiters), 1 body (two), 2 footer (one).
fn delimiterOf(text: []const u8, delim: []const u8) ?usize {
    if (delim.len == 0 or text.len == 0 or text.len > delim.len * 3 or text.len % delim.len != 0) return null;
    const times = text.len / delim.len;
    var i: usize = 0;
    while (i < times) : (i += 1) {
        if (!std.mem.eql(u8, text[i * delim.len ..][0..delim.len], delim)) return null;
    }
    return 3 - times;
}

fn writeNumber(ctx: *applet.Ctx, n: i64, format: Format, width: usize) !void {
    var tmp: [24]u8 = undefined;
    const digits = std.fmt.bufPrint(&tmp, "{d}", .{@abs(n)}) catch unreachable;
    const neg = n < 0;
    const len = digits.len + @intFromBool(neg);
    const fill = if (width > len) width - len else 0;
    switch (format) {
        .ln => {
            if (neg) try ctx.out.writeAll("-");
            try ctx.out.writeAll(digits);
            try ctx.out.splatByteAll(' ', fill);
        },
        .rn => {
            try ctx.out.splatByteAll(' ', fill);
            if (neg) try ctx.out.writeAll("-");
            try ctx.out.writeAll(digits);
        },
        .rz => {
            if (neg) try ctx.out.writeAll("-");
            try ctx.out.splatByteAll('0', fill);
            try ctx.out.writeAll(digits);
        },
    }
}

test "nl's cases" {
    try @import("casetest.zig").run(@embedFile("testdata/nl.cases"), &run);
}

test "nl where the reference tool is wrong or unable, written by hand" {
    try @import("casetest.zig").run(@embedFile("testdata/nl_hand.cases"), &run);
}

test "delimiterOf" {
    try std.testing.expectEqual(@as(?usize, 2), delimiterOf("\\:", "\\:"));
    try std.testing.expectEqual(@as(?usize, 1), delimiterOf("\\:\\:", "\\:"));
    try std.testing.expectEqual(@as(?usize, 0), delimiterOf("\\:\\:\\:", "\\:"));
    try std.testing.expectEqual(@as(?usize, null), delimiterOf("\\:\\:\\:\\:", "\\:"));
    try std.testing.expectEqual(@as(?usize, null), delimiterOf("\\:x", "\\:"));
    try std.testing.expectEqual(@as(?usize, null), delimiterOf("", "\\:"));
    try std.testing.expectEqual(@as(?usize, null), delimiterOf("\\", "\\:"));
}
