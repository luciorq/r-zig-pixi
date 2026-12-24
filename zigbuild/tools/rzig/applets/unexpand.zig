//! unexpand: spaces to tabs (POSIX.1-2024 unexpand). `-` and no operand
//! are stdin. A run of blanks (spaces and tabs) that crosses a tab stop
//! becomes tabs, and spaces for what is left; a lone space before a stop
//! stays a space. Options: -a and --all (every run, not only the one at
//! the start of the line), -t LIST and --tabs=LIST (the tab stops as in
//! expand, the default every 8; -t implies -a), -f and --first-only (only
//! the run at the start of the line; overrides -a and -t's -a), and the old
//! form `-N` or `-A,B,C` for -t. A backspace goes back a column, every
//! other byte is one column. The last line keeps its missing newline. A
//! file that cannot be read gets a message, the others are still done, and
//! the exit status is 1.
const std = @import("std");
const applet = @import("applet.zig");
const opts = @import("opts.zig");
const t1io = @import("t1io.zig");

const longs = [_]opts.Long{
    .{ .name = "all", .short = 'a' },
    .{ .name = "first-only", .short = 'f' },
    .{ .name = "tabs", .arg = true, .short = 't' },
};

pub fn run(ctx: *applet.Ctx, args: []const []const u8) anyerror!u8 {
    const argv = try t1io.oldTabs(ctx.arena, args);
    var p: opts.Parser = .{ .args = argv, .shorts = "aft:", .longs = &longs, .permute = true };
    var all = false;
    var first_only = false;
    var tabs: t1io.Tabs = .{};
    while (p.next(ctx.arena) catch |e| return p.report(ctx, e)) |o| switch (o.short) {
        'a' => all = true,
        'f' => first_only = true,
        't' => {
            tabs = (try t1io.parseTabs(ctx, o.arg.?)) orelse return 1;
            all = true;
        },
        else => unreachable,
    };
    if (first_only) all = false;
    const operands: []const []const u8 = if (p.rest().len == 0) &.{"-"} else p.rest();
    const buf = try ctx.arena.alloc(u8, t1io.buf_size);
    var status: u8 = 0;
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
            try convert(ctx, line.text, tabs, all);
            if (line.terminated) try ctx.out.writeByte('\n');
        }
    }
    return status;
}

fn isBlank(c: u8) bool {
    return c == ' ' or c == '\t';
}

fn convert(ctx: *applet.Ctx, text: []const u8, tabs: t1io.Tabs, all: bool) !void {
    var col: u64 = 0;
    var leading = true;
    var from: usize = 0; // text[from..i] is copied as it is
    var i: usize = 0;
    while (i < text.len) {
        const c = text[i];
        if (!isBlank(c)) {
            leading = false;
            if (c == 0x08) {
                if (col > 0) col -= 1;
            } else col += 1;
            i += 1;
            continue;
        }
        var j = i;
        var end_col = col;
        while (j < text.len and isBlank(text[j])) : (j += 1) {
            end_col = if (text[j] == '\t') tabs.after(end_col) else end_col + 1;
        }
        if (leading or all) {
            try ctx.out.writeAll(text[from..i]);
            // The blanks of the run are taken in order. Each tab stop they
            // reach turns the blanks since the last one into a tab. A run
            // of one space that reaches a stop stays a space (the first
            // blank of a run is held back until the next one shows whether
            // it is alone); one at the start of the line is a tab. When
            // the stop is the last one of the list the held space stays a
            // space. What lies past the last stop, and what does not reach
            // one, is written as it is.
            var pend: usize = i;
            var p0 = col;
            var cc = col;
            var held = false;
            var k = i;
            while (k < j) : (k += 1) {
                const ch = text[k];
                if (held) {
                    if (tabs.next(cc) == null) {
                        try ctx.out.writeAll(text[pend..k]);
                    } else {
                        try ctx.out.writeByte('\t');
                    }
                    pend = k;
                    p0 = cc;
                    held = false;
                }
                cc = if (ch == '\t') tabs.after(cc) else cc + 1;
                if (tabs.next(p0)) |stop| {
                    if (cc >= stop) {
                        if (k == i and ch == ' ' and !leading) {
                            held = true;
                        } else {
                            try ctx.out.writeByte('\t');
                            pend = k + 1;
                            p0 = cc;
                        }
                    }
                }
            }
            try ctx.out.writeAll(text[pend..j]);
            from = j;
        }
        col = end_col;
        i = j;
    }
    try ctx.out.writeAll(text[from..]);
}

test "unexpand's cases" {
    try @import("casetest.zig").run(@embedFile("testdata/unexpand.cases"), &run);
}

test "unexpand where the reference tool differs, written by hand" {
    try @import("casetest.zig").run(@embedFile("testdata/unexpand_hand.cases"), &run);
}
