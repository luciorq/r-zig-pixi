//! echo: its arguments, joined by one space and ended by a newline, as
//! the host's /usr/bin/echo (GNU style) writes them. Options, only at the
//! start and only whole words made of these letters: -n (no newline),
//! -e (interpret escapes), -E (do not; the default), the last of -e and
//! -E winning. Anything else, `--` too, is text. The escapes of -e: \a \b
//! \c (end of all output, newline included) \e \f \n \r \t \v \\ \0NNN
//! (up to three octal digits after the zero) and \xHH (one or two hex
//! digits); any other backslash stays as it is. --help and --version
//! are text.
const std = @import("std");
const Io = std.Io;
const applet = @import("applet.zig");

pub fn run(ctx: *applet.Ctx, args: []const []const u8) anyerror!u8 {
    var newline = true;
    var escapes = false;
    var first: usize = 0;
    while (first < args.len) : (first += 1) {
        const a = args[first];
        if (a.len < 2 or a[0] != '-') break;
        if (std.mem.indexOfNone(u8, a[1..], "neE") != null) break;
        for (a[1..]) |c| switch (c) {
            'n' => newline = false,
            'e' => escapes = true,
            else => escapes = false,
        };
    }
    for (args[first..], 0..) |a, k| {
        if (k > 0) try ctx.out.writeByte(' ');
        if (!escapes) {
            try ctx.out.writeAll(a);
        } else if (try writeEscaped(ctx.out, a)) {
            return 0;
        }
    }
    if (newline) try ctx.out.writeByte('\n');
    return 0;
}

/// `text` with its escapes undone; true when \c ended the output.
fn writeEscaped(out: *Io.Writer, text: []const u8) !bool {
    var i: usize = 0;
    while (i < text.len) : (i += 1) {
        const c = text[i];
        if (c != '\\' or i + 1 == text.len) {
            try out.writeByte(c);
            continue;
        }
        i += 1;
        switch (text[i]) {
            'a' => try out.writeByte(7),
            'b' => try out.writeByte(8),
            'e' => try out.writeByte(27),
            'f' => try out.writeByte(12),
            'n' => try out.writeByte('\n'),
            'r' => try out.writeByte('\r'),
            't' => try out.writeByte('\t'),
            'v' => try out.writeByte(11),
            '\\' => try out.writeByte('\\'),
            'c' => return true,
            '0' => {
                var v: u32 = 0;
                var n: usize = 0;
                while (n < 3 and i + 1 < text.len and text[i + 1] >= '0' and text[i + 1] <= '7') : (n += 1) {
                    i += 1;
                    v = v * 8 + (text[i] - '0');
                }
                try out.writeByte(@truncate(v));
            },
            'x' => {
                var v: u32 = 0;
                var n: usize = 0;
                while (n < 2 and i + 1 < text.len) : (n += 1) {
                    const d = std.fmt.charToDigit(text[i + 1], 16) catch break;
                    i += 1;
                    v = v * 16 + d;
                }
                if (n == 0) try out.writeAll("\\x") else try out.writeByte(@truncate(v));
            },
            else => |o| {
                try out.writeByte('\\');
                try out.writeByte(o);
            },
        }
    }
    return false;
}

test "echo's cases" {
    try @import("casetest.zig").run(@embedFile("testdata/echo.cases"), &run);
}
