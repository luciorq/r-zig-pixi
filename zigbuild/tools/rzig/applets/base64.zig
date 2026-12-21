//! base64: encodes its operand (a file; `-` and no operand are stdin) as
//! RFC 4648's standard alphabet (padded with `=`), in lines of 76
//! characters, or decodes it.
//!
//! Encoding: -w/--wrap COLS sets the line length (0: no line breaks and no
//! final newline); every other output ends in a newline; an empty input
//! gives an empty output.
//!
//! Decoding (-d/--decode): newlines (and CRs) in the input are skipped;
//! any other byte outside the alphabet is an error, except with
//! -i/--ignore-garbage, which skips it. `=` padding must complete a group
//! of four (`YQ==`, `YWI=`) and may be followed by further groups; a final
//! group that is not complete, a `=` anywhere else, or a data character
//! after padding in the same group is an error. Everything decoded before
//! the error has been written; the message is `invalid input` and the
//! status 1. The bits that padding leaves over are not checked.
//!
//! Other options: --help, --version. A bad COLS, a second operand, a file
//! that cannot be read: a message and status 1. Any other option is exit
//! status 2.
const std = @import("std");
const mem = std.mem;
const Io = std.Io;
const applet = @import("applet.zig");
const opts = @import("opts.zig");

const alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";

const sextet = blk: {
    var t: [256]u8 = @splat(0xff);
    for (alphabet, 0..) |c, i| t[c] = @intCast(i);
    break :blk t;
};

const Wrapper = struct {
    out: *Io.Writer,
    wrap: usize,
    col: usize = 0,

    fn put(w: *Wrapper, text: []const u8) Io.Writer.Error!void {
        if (w.wrap == 0) return w.out.writeAll(text);
        var rest = text;
        while (rest.len > 0) {
            const take = @min(w.wrap - w.col, rest.len);
            try w.out.writeAll(rest[0..take]);
            rest = rest[take..];
            w.col += take;
            if (w.col == w.wrap) {
                try w.out.writeByte('\n');
                w.col = 0;
            }
        }
    }

    fn finish(w: *Wrapper) Io.Writer.Error!void {
        if (w.wrap > 0 and w.col > 0) try w.out.writeByte('\n');
    }
};

const Failure = error{InvalidInput};

/// Encodes everything `r` gives to `out`.
fn encode(r: *Io.Reader, out: *Io.Writer, wrap: usize) !void {
    var inbuf: [3 * 8192]u8 = undefined;
    var outbuf: [4 * 8192]u8 = undefined;
    var w: Wrapper = .{ .out = out, .wrap = wrap };
    while (true) {
        const n = try r.readSliceShort(&inbuf);
        if (n > 0) {
            const enc = std.base64.standard.Encoder.encode(&outbuf, inbuf[0..n]);
            try w.put(enc);
        }
        if (n < inbuf.len) break;
    }
    try w.finish();
}

/// Decodes everything `r` gives to `out`; error.InvalidInput after writing
/// what came before the fault.
fn decode(r: *Io.Reader, out: *Io.Writer, ignore_garbage: bool) !void {
    var inbuf: [16384]u8 = undefined;
    var q: [4]u8 = undefined;
    var nq: usize = 0;
    var pad: usize = 0;
    while (true) {
        const n = try r.readSliceShort(&inbuf);
        for (inbuf[0..n]) |c| {
            if (c == '\n' or c == '\r') continue;
            if (c == '=') {
                if (nq < 2) return error.InvalidInput;
                pad += 1;
                // two sextets need `==`, three need `=`
                if (pad == 4 - nq) {
                    try out.writeByte(q[0] << 2 | q[1] >> 4);
                    if (nq == 3) try out.writeByte(q[1] << 4 | q[2] >> 2);
                    nq = 0;
                    pad = 0;
                }
                continue;
            }
            const v = sextet[c];
            if (v == 0xff) {
                if (ignore_garbage) continue;
                return error.InvalidInput;
            }
            if (pad > 0) return error.InvalidInput;
            q[nq] = v;
            nq += 1;
            if (nq == 4) {
                try out.writeAll(&.{ q[0] << 2 | q[1] >> 4, q[1] << 4 | q[2] >> 2, q[2] << 6 | q[3] });
                nq = 0;
            }
        }
        if (n < inbuf.len) break;
    }
    if (nq != 0) return error.InvalidInput;
}

pub fn run(ctx: *applet.Ctx, args: []const []const u8) anyerror!u8 {
    const longs = [_]opts.Long{
        .{ .name = "decode", .short = 'd' },
        .{ .name = "ignore-garbage", .short = 'i' },
        .{ .name = "wrap", .arg = true, .short = 'w' },
        .{ .name = "help" },
        .{ .name = "version" },
    };
    var p: opts.Parser = .{ .args = args, .shorts = "diw:", .longs = &longs, .permute = true };
    var decoding = false;
    var ignore = false;
    var wrap: usize = 76;
    while (p.next(ctx.arena) catch |e| return p.report(ctx, e)) |o| switch (o.short) {
        'd' => decoding = true,
        'i' => ignore = true,
        'w' => wrap = std.fmt.parseInt(usize, o.arg.?, 10) catch return ctx.fail("invalid wrap size: '{s}'", .{o.arg.?}),
        else => if (mem.eql(u8, o.long, "help")) {
            try ctx.out.writeAll("Usage: base64 [OPTION]... [FILE]\nBase64 encode or decode FILE, or standard input, to standard output.\n" ++
                "  -d, --decode          decode data\n  -i, --ignore-garbage  when decoding, ignore non-alphabet characters\n" ++
                "  -w, --wrap=COLS       wrap encoded lines after COLS characters (default 76, 0 to disable)\n");
            return 0;
        } else {
            try ctx.out.print("{s} (rzig applets)\n", .{ctx.name});
            return 0;
        },
    };
    const operands = p.rest();
    if (operands.len > 1) return ctx.fail("extra operand '{s}'", .{operands[1]});
    const name: []const u8 = if (operands.len == 0) "-" else operands[0];
    if (mem.eql(u8, name, "-")) return finish(ctx, ctx.in, decoding, ignore, wrap, name, null);
    const file = ctx.cwd.openFile(ctx.io, ctx.operand(name), .{}) catch |err| return ctx.fail("{s}: {s}", .{ name, applet.errText(err) });
    defer file.close(ctx.io);
    var rbuf: [65536]u8 = undefined;
    var r = file.readerStreaming(ctx.io, &rbuf);
    return finish(ctx, &r.interface, decoding, ignore, wrap, name, &r);
}

fn finish(ctx: *applet.Ctx, r: *Io.Reader, decoding: bool, ignore: bool, wrap: usize, name: []const u8, file: ?*Io.File.Reader) anyerror!u8 {
    const result = if (decoding) decode(r, ctx.out, ignore) else encode(r, ctx.out, wrap);
    result catch |err| switch (err) {
        error.InvalidInput => return ctx.fail("invalid input", .{}),
        error.ReadFailed => {
            const why: anyerror = if (file) |f| (f.err orelse error.InputOutput) else error.InputOutput;
            return ctx.fail("{s}: {s}", .{ name, applet.errText(why) });
        },
        else => |e| return e,
    };
    return 0;
}

test "base64's cases" {
    try @import("casetest.zig").run(@embedFile("testdata/base64.cases"), &run);
}
