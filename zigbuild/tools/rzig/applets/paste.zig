//! paste: lines of files side by side (POSIX.1-2024 paste, with GNU's -z).
//! Operands: files, `-` for stdin (several `-` take stdin's lines in turn);
//! no operand is stdin. Options: -d LIST (the delimiters, used in turn and
//! starting again for each line; \n, \t, \\ and \0 (no delimiter at all)
//! as escapes; any other escaped byte is that byte; default TAB), -s
//! (serial: one output line per file, its lines joined), -z (lines end at
//! NUL, in the input and the output), --delimiters, --serial,
//! --zero-terminated. A file that runs out of lines before the others
//! gives empty fields. Every output line ends with the terminator. In the
//! parallel form a file that cannot be opened ends paste with a message
//! before anything is written, the exit status 1; with -s the other files
//! are still done.
const std = @import("std");
const applet = @import("applet.zig");
const opts = @import("opts.zig");
const t1io = @import("t1io.zig");

const longs = [_]opts.Long{
    .{ .name = "delimiters", .arg = true, .short = 'd' },
    .{ .name = "serial", .short = 's' },
    .{ .name = "zero-terminated", .short = 'z' },
};

/// The delimiters of a -d list; null (and a message) for a trailing
/// backslash.
fn parseDelims(ctx: *applet.Ctx, s: []const u8) !?[]const []const u8 {
    var list: std.ArrayList([]const u8) = .empty;
    var i: usize = 0;
    while (i < s.len) {
        if (s[i] != '\\') {
            try list.append(ctx.arena, s[i .. i + 1]);
            i += 1;
            continue;
        }
        if (i + 1 >= s.len) {
            _ = ctx.fail("delimiter list ends with an unescaped backslash: {s}", .{s});
            return null;
        }
        const e = s[i + 1];
        try list.append(ctx.arena, switch (e) {
            '0' => "",
            'n' => "\n",
            't' => "\t",
            else => s[i + 1 .. i + 2],
        });
        i += 2;
    }
    if (list.items.len == 0) try list.append(ctx.arena, "");
    return list.items;
}

const Input = struct { name: []const u8, src: t1io.Source = .{}, lines: *t1io.Lines };

pub fn run(ctx: *applet.Ctx, args: []const []const u8) anyerror!u8 {
    var p: opts.Parser = .{ .args = args, .shorts = "d:sz", .longs = &longs, .permute = true };
    var delim_arg: []const u8 = "\t";
    var serial = false;
    var term: u8 = '\n';
    while (p.next(ctx.arena) catch |e| return p.report(ctx, e)) |o| switch (o.short) {
        'd' => delim_arg = o.arg.?,
        's' => serial = true,
        'z' => term = 0,
        else => unreachable,
    };
    const delims = (try parseDelims(ctx, delim_arg)) orelse return 1;
    const operands: []const []const u8 = if (p.rest().len == 0) &.{"-"} else p.rest();

    var status: u8 = 0;
    var inputs: std.ArrayList(*Input) = .empty;
    var stdin_lines: ?*t1io.Lines = null;
    defer for (inputs.items) |in| in.src.close(ctx);
    for (operands) |name| {
        const in = try ctx.arena.create(Input);
        in.* = .{ .name = name, .lines = undefined };
        const is_stdin = std.mem.eql(u8, name, "-");
        if (is_stdin and stdin_lines != null) {
            in.lines = stdin_lines.?;
        } else {
            const buf = try ctx.arena.alloc(u8, t1io.buf_size);
            in.src.open(ctx, name, buf) catch |err| {
                status = ctx.fail("{s}: {s}", .{ name, applet.errText(err) });
                if (serial) continue;
                return status;
            };
            in.lines = try ctx.arena.create(t1io.Lines);
            in.lines.* = .{ .r = in.src.r, .delim = term };
            if (is_stdin) stdin_lines = in.lines;
        }
        try inputs.append(ctx.arena, in);
    }

    if (serial) {
        for (inputs.items) |in| {
            var k: usize = 0;
            while (nextLine(ctx, in)) |line| : (k += 1) {
                const l = line orelse break;
                if (k > 0) try ctx.out.writeAll(delims[(k - 1) % delims.len]);
                try ctx.out.writeAll(l);
            } else |_| {
                status = readFailed(ctx, in);
            }
            try ctx.out.writeByte(term);
        }
        return status;
    }

    var row: std.ArrayList(u8) = .empty;
    while (true) {
        row.clearRetainingCapacity();
        var any = false;
        for (inputs.items, 0..) |in, i| {
            if (i > 0) try row.appendSlice(ctx.arena, delims[(i - 1) % delims.len]);
            const line = nextLine(ctx, in) catch return readFailed(ctx, in);
            if (line) |l| {
                any = true;
                try row.appendSlice(ctx.arena, l);
            }
        }
        if (!any) break;
        try row.append(ctx.arena, term);
        try ctx.out.writeAll(row.items);
    }
    return status;
}

/// The next line of an input without its terminator; null at the end.
fn nextLine(ctx: *applet.Ctx, in: *Input) error{ ReadFailed, OutOfMemory }!?[]const u8 {
    const line = in.lines.next(ctx.arena) catch |err| switch (err) {
        error.ReadFailed => return error.ReadFailed,
        error.OutOfMemory => return error.OutOfMemory,
    };
    return if (line) |l| l.text else null;
}

fn readFailed(ctx: *applet.Ctx, in: *Input) u8 {
    return ctx.fail("{s}: {s}", .{ t1io.displayName(in.name), applet.errText(in.src.readError()) });
}

test "paste's cases" {
    try @import("casetest.zig").run(@embedFile("testdata/paste.cases"), &run);
}

test "paste where the reference tool differs, written by hand" {
    try @import("casetest.zig").run(@embedFile("testdata/paste_hand.cases"), &run);
}
