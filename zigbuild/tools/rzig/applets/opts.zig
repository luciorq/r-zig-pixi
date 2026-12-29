//! Command-line options as POSIX's getopt and GNU's long options read
//! them: clustered letters (`-ab`), an argument joined or apart (`-n3`,
//! `-n 3`), `--` ends the options, `--name`, `--name=value` and a unique
//! prefix of a long name. By default the first operand ends the options
//! (POSIX); `permute` takes options after operands too (GNU).
//!
//!     var p: opts.Parser = .{ .args = args, .shorts = "nb:", .longs = &.{.{ .name = "number", .short = 'n' }} };
//!     while (p.next(ctx.arena) catch |e| return p.report(ctx, e)) |o| switch (o.short) {
//!         'n' => number = true,
//!         'b' => width = o.arg.?,
//!         else => unreachable,
//!     };
//!     const operands = p.rest();
const std = @import("std");
const mem = std.mem;
const Allocator = mem.Allocator;
const applet = @import("applet.zig");

pub const Long = struct {
    name: []const u8,
    arg: bool = false,
    /// The letter this option is reported as; 0 for a long-only option
    /// (then `Opt.long` tells which).
    short: u8 = 0,
};

pub const Opt = struct {
    short: u8 = 0,
    long: []const u8 = "",
    arg: ?[]const u8 = null,
};

pub const Error = error{ UnknownOption, MissingArgument, UnexpectedArgument } || Allocator.Error;

pub const Parser = struct {
    args: []const []const u8,
    /// getopt's string: each option letter, `:` after one that takes an argument.
    shorts: []const u8 = "",
    longs: []const Long = &.{},
    permute: bool = false,
    i: usize = 0,
    pos: usize = 0,
    operands: std.ArrayList([]const u8) = .empty,
    /// After an error: the option at fault (a letter, or a long name).
    bad: []const u8 = "",
    bad_long: bool = false,

    /// The next option, or null when only operands are left (`rest`).
    pub fn next(p: *Parser, arena: Allocator) Error!?Opt {
        while (true) {
            if (p.pos == 0) {
                if (p.i >= p.args.len) return null;
                const a = p.args[p.i];
                if (mem.eql(u8, a, "--")) {
                    p.i += 1;
                    try p.takeRest(arena);
                    return null;
                }
                if (a.len < 2 or a[0] != '-') {
                    if (p.permute) {
                        try p.operands.append(arena, a);
                        p.i += 1;
                        continue;
                    }
                    try p.takeRest(arena);
                    return null;
                }
                if (a[1] == '-') return try p.long(a);
                p.pos = 1;
            }
            const a = p.args[p.i];
            const c = a[p.pos];
            const at = mem.indexOfScalar(u8, p.shorts, c);
            if (c == ':' or at == null) {
                p.bad = a[p.pos .. p.pos + 1];
                p.bad_long = false;
                return error.UnknownOption;
            }
            const takes = at.? + 1 < p.shorts.len and p.shorts[at.? + 1] == ':';
            if (!takes) {
                p.pos += 1;
                if (p.pos == a.len) {
                    p.pos = 0;
                    p.i += 1;
                }
                return .{ .short = c };
            }
            var arg: []const u8 = undefined;
            if (p.pos + 1 < a.len) {
                arg = a[p.pos + 1 ..];
            } else if (p.i + 1 < p.args.len) {
                p.i += 1;
                arg = p.args[p.i];
            } else {
                p.bad = a[p.pos .. p.pos + 1];
                p.bad_long = false;
                return error.MissingArgument;
            }
            p.pos = 0;
            p.i += 1;
            return .{ .short = c, .arg = arg };
        }
    }

    fn long(p: *Parser, a: []const u8) Error!?Opt {
        const body = a[2..];
        const eq = mem.indexOfScalar(u8, body, '=');
        const name = body[0 .. eq orelse body.len];
        p.bad = name;
        p.bad_long = true;
        var found: ?Long = null;
        var several = false;
        for (p.longs) |l| {
            if (mem.eql(u8, l.name, name)) {
                found = l;
                several = false;
                break;
            }
            if (mem.startsWith(u8, l.name, name)) {
                if (found != null) several = true else found = l;
            }
        }
        const l = found orelse return error.UnknownOption;
        if (several) return error.UnknownOption;
        p.i += 1;
        var arg: ?[]const u8 = null;
        if (l.arg) {
            if (eq) |e| arg = body[e + 1 ..] else if (p.i < p.args.len) {
                arg = p.args[p.i];
                p.i += 1;
            } else return error.MissingArgument;
        } else if (eq != null) return error.UnexpectedArgument;
        return .{ .short = l.short, .long = l.name, .arg = arg };
    }

    fn takeRest(p: *Parser, arena: Allocator) Allocator.Error!void {
        try p.operands.appendSlice(arena, p.args[p.i..]);
        p.i = p.args.len;
    }

    /// The operands, once `next` has returned null.
    pub fn rest(p: *const Parser) []const []const u8 {
        return p.operands.items;
    }

    /// The message for an error of `next`, and exit status 2.
    pub fn report(p: *const Parser, ctx: *applet.Ctx, err: Error) u8 {
        const dash: []const u8 = if (p.bad_long) "--" else "-";
        switch (err) {
            error.UnknownOption => ctx.warn("unknown option {s}{s}", .{ dash, p.bad }),
            error.MissingArgument => ctx.warn("option {s}{s} needs an argument", .{ dash, p.bad }),
            error.UnexpectedArgument => ctx.warn("option {s}{s} takes no argument", .{ dash, p.bad }),
            error.OutOfMemory => ctx.warn("out of memory", .{}),
        }
        return 2;
    }
};

const testing = std.testing;

fn collect(arena: Allocator, p: *Parser) ![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    while (try p.next(arena)) |o| {
        if (o.short != 0) try out.append(arena, o.short) else try out.appendSlice(arena, o.long);
        if (o.arg) |v| {
            try out.append(arena, '=');
            try out.appendSlice(arena, v);
        }
        try out.append(arena, ' ');
    }
    for (p.rest()) |r| {
        try out.appendSlice(arena, "[");
        try out.appendSlice(arena, r);
        try out.appendSlice(arena, "]");
    }
    return out.items;
}

test "clusters, arguments joined and apart, --, the first operand ends the options" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var p: Parser = .{ .args = &.{ "-ab", "-n3", "-n", "4", "x", "-a", "--", "y" }, .shorts = "abn:" };
    try testing.expectEqualStrings("a b n=3 n=4 [x][-a][--][y]", try collect(arena, &p));
    var q: Parser = .{ .args = &.{ "-a", "--", "-b", "y" }, .shorts = "ab" };
    try testing.expectEqualStrings("a [-b][y]", try collect(arena, &q));
    var r: Parser = .{ .args = &.{ "x", "-a", "-", "y" }, .shorts = "ab", .permute = true };
    try testing.expectEqualStrings("a [x][-][y]", try collect(arena, &r));
}

test "long options: exact, prefix, =value, the next word; errors" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const longs = [_]Long{ .{ .name = "number", .short = 'n' }, .{ .name = "width", .arg = true, .short = 'w' }, .{ .name = "null" } };
    var p: Parser = .{ .args = &.{ "--number", "--wid=5", "--width", "6", "--null", "f" }, .shorts = "nw:", .longs = &longs };
    try testing.expectEqualStrings("n w=5 w=6 null [f]", try collect(arena, &p));
    var a: Parser = .{ .args = &.{"--nu"}, .longs = &longs };
    try testing.expectError(error.UnknownOption, a.next(arena));
    var b: Parser = .{ .args = &.{"--width"}, .longs = &longs };
    try testing.expectError(error.MissingArgument, b.next(arena));
    var c: Parser = .{ .args = &.{"--number=1"}, .longs = &longs };
    try testing.expectError(error.UnexpectedArgument, c.next(arena));
    var d: Parser = .{ .args = &.{"-ax"}, .shorts = "a" };
    _ = try d.next(arena);
    try testing.expectError(error.UnknownOption, d.next(arena));
    try testing.expectEqualStrings("x", d.bad);
    var e: Parser = .{ .args = &.{"-n"}, .shorts = "n:" };
    try testing.expectError(error.MissingArgument, e.next(arena));
}
