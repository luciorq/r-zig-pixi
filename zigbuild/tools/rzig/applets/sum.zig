//! sum: a checksum and the size in blocks of each operand (`-` and no
//! operand are stdin), as the traditional BSD and System V tools print
//! them. The BSD sum (-r, the default) is a 16-bit checksum that rotates
//! right by one bit before adding each byte, and is printed as five digits
//! with the size in 1024-byte blocks right-aligned in five columns. The
//! System V sum (-s, --sysv) adds the bytes, folds the 32-bit total into 16
//! bits, and is printed with the size in 512-byte blocks, neither padded.
//! Sizes are rounded up. The name follows, unless the only operand is
//! stdin. A file that cannot be read gets a message, the others are still
//! done, and the status is 1.
//!
//! Options: -r, -s/--sysv (the later of the two wins), --help, --version;
//! any other option is exit status 2.
const std = @import("std");
const mem = std.mem;
const Io = std.Io;
const applet = @import("applet.zig");
const opts = @import("opts.zig");

const Sums = struct { bsd: u16 = 0, sysv: u32 = 0, len: u64 = 0 };

fn feed(s: *Sums, bytes: []const u8) void {
    var b = s.bsd;
    var v = s.sysv;
    for (bytes) |c| {
        b = (b >> 1) | (b << 15);
        b +%= c;
        v +%= c;
    }
    s.bsd = b;
    s.sysv = v;
    s.len += bytes.len;
}

fn sumReader(r: *Io.Reader) error{ReadFailed}!Sums {
    var buf: [65536]u8 = undefined;
    var s: Sums = .{};
    while (true) {
        const n = try r.readSliceShort(&buf);
        feed(&s, buf[0..n]);
        if (n < buf.len) return s;
    }
}

fn sumPath(ctx: *applet.Ctx, name: []const u8) anyerror!Sums {
    if (mem.eql(u8, name, "-")) return sumReader(ctx.in) catch error.InputOutput;
    const file = try ctx.cwd.openFile(ctx.io, ctx.operand(name), .{});
    defer file.close(ctx.io);
    var rbuf: [65536]u8 = undefined;
    var r = file.readerStreaming(ctx.io, &rbuf);
    return sumReader(&r.interface) catch return r.err orelse error.InputOutput;
}

/// The System V checksum of the byte total: folded twice into 16 bits.
fn sysvFold(total: u32) u32 {
    const r = (total & 0xffff) + (total >> 16);
    return (r & 0xffff) + (r >> 16);
}

fn blocks(len: u64, size: u64) u64 {
    return (len + size - 1) / size;
}

pub fn run(ctx: *applet.Ctx, args: []const []const u8) anyerror!u8 {
    const longs = [_]opts.Long{
        .{ .name = "sysv", .short = 's' },
        .{ .name = "help" },
        .{ .name = "version" },
    };
    var p: opts.Parser = .{ .args = args, .shorts = "rs", .longs = &longs, .permute = true };
    var sysv = false;
    while (p.next(ctx.arena) catch |e| return p.report(ctx, e)) |o| switch (o.short) {
        'r' => sysv = false,
        's' => sysv = true,
        else => if (mem.eql(u8, o.long, "help")) {
            try ctx.out.writeAll("Usage: sum [OPTION]... [FILE]...\nPrint checksum and block counts for each FILE.\n  -r         use the BSD sum algorithm, 1K blocks (default)\n  -s, --sysv use the System V sum algorithm, 512 byte blocks\n");
            return 0;
        } else {
            try ctx.out.print("{s} (rzig applets)\n", .{ctx.name});
            return 0;
        },
    };
    const operands: []const []const u8 = if (p.rest().len == 0) &.{"-"} else p.rest();
    const show_name = operands.len > 1 or !mem.eql(u8, operands[0], "-");
    var status: u8 = 0;
    for (operands) |name| {
        const s = sumPath(ctx, name) catch |err| {
            status = ctx.fail("{s}: {s}", .{ name, applet.errText(err) });
            continue;
        };
        if (sysv) {
            try ctx.out.print("{d} {d}", .{ sysvFold(s.sysv), blocks(s.len, 512) });
        } else {
            try ctx.out.print("{d:0>5} {d: >5}", .{ s.bsd, blocks(s.len, 1024) });
        }
        if (show_name) try ctx.out.print(" {s}", .{name});
        try ctx.out.writeByte('\n');
    }
    return status;
}

test "sums of known inputs" {
    var s: Sums = .{};
    feed(&s, "abc");
    try std.testing.expectEqual(@as(u16, 16556), s.bsd);
    try std.testing.expectEqual(@as(u32, 294), sysvFold(s.sysv));
    // the System V total does not wrap at 32 bits before the fold
    var big: Sums = .{};
    big.sysv = 0xffffffff;
    try std.testing.expectEqual(@as(u32, 0xffff), sysvFold(big.sysv));
    // 100000 zero bytes: blocks
    try std.testing.expectEqual(@as(u64, 98), blocks(100000, 1024));
    try std.testing.expectEqual(@as(u64, 196), blocks(100000, 512));
    try std.testing.expectEqual(@as(u64, 0), blocks(0, 512));
}

test "sum's cases" {
    try @import("casetest.zig").run(@embedFile("testdata/sum.cases"), &run);
}
