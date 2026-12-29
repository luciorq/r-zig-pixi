//! cksum: for each operand (`-` and no operand are stdin) the POSIX CRC of
//! its bytes, its length in bytes, and the name, as `CRC SIZE NAME` (no
//! name for stdin). The CRC is POSIX.1's: the polynomial 0x04C11DB7, bytes
//! taken most significant bit first, the length (its significant bytes,
//! least significant first) fed in after the data, the result complemented.
//! A file that cannot be read gets a message, the others are still done,
//! and the status is 1.
//!
//! Options: -a/--algorithm crc (the only algorithm; any other name is exit
//! status 2 with a message), --help, --version. Every other option of GNU's
//! cksum (--tag, --untagged, --raw, -c, -l, -z, ...) is exit status 2.
const std = @import("std");
const mem = std.mem;
const Io = std.Io;
const applet = @import("applet.zig");
const opts = @import("opts.zig");

const table = blk: {
    @setEvalBranchQuota(10000);
    var t: [256]u32 = undefined;
    for (&t, 0..) |*e, i| {
        var c: u32 = @as(u32, @intCast(i)) << 24;
        for (0..8) |_| c = if (c & 0x80000000 != 0) (c << 1) ^ 0x04C11DB7 else c << 1;
        e.* = c;
    }
    break :blk t;
};

/// The POSIX CRC of bytes fed in pieces.
pub const Crc = struct {
    crc: u32 = 0,
    len: u64 = 0,

    pub fn update(s: *Crc, bytes: []const u8) void {
        var c = s.crc;
        for (bytes) |b| c = (c << 8) ^ table[@as(u8, @truncate(c >> 24)) ^ b];
        s.crc = c;
        s.len += bytes.len;
    }

    pub fn final(s: Crc) u32 {
        var c = s.crc;
        var n = s.len;
        while (n != 0) : (n >>= 8) c = (c << 8) ^ table[@as(u8, @truncate(c >> 24)) ^ @as(u8, @truncate(n))];
        return ~c;
    }
};

fn sumReader(r: *Io.Reader) error{ReadFailed}!Crc {
    var buf: [65536]u8 = undefined;
    var s: Crc = .{};
    while (true) {
        const n = try r.readSliceShort(&buf);
        s.update(buf[0..n]);
        if (n < buf.len) return s;
    }
}

fn sumPath(ctx: *applet.Ctx, name: []const u8) anyerror!Crc {
    if (mem.eql(u8, name, "-")) return sumReader(ctx.in) catch error.InputOutput;
    const file = try ctx.cwd.openFile(ctx.io, ctx.operand(name), .{});
    defer file.close(ctx.io);
    var rbuf: [65536]u8 = undefined;
    var r = file.readerStreaming(ctx.io, &rbuf);
    return sumReader(&r.interface) catch return r.err orelse error.InputOutput;
}

pub fn run(ctx: *applet.Ctx, args: []const []const u8) anyerror!u8 {
    const longs = [_]opts.Long{
        .{ .name = "algorithm", .arg = true, .short = 'a' },
        .{ .name = "help" },
        .{ .name = "version" },
    };
    var p: opts.Parser = .{ .args = args, .shorts = "a:", .longs = &longs, .permute = true };
    while (p.next(ctx.arena) catch |e| return p.report(ctx, e)) |o| {
        if (o.short == 'a') {
            if (!mem.eql(u8, o.arg.?, "crc")) return ctx.usage("algorithm '{s}' is not supported (only crc)", .{o.arg.?});
        } else if (mem.eql(u8, o.long, "help")) {
            try ctx.out.writeAll("Usage: cksum [OPTION]... [FILE]...\nPrint the POSIX CRC checksum and byte count of each FILE.\n  -a, --algorithm=crc  the only algorithm\n");
            return 0;
        } else try ctx.out.print("{s} (rzig applets)\n", .{ctx.name});
    }
    const operands: []const []const u8 = if (p.rest().len == 0) &.{"-"} else p.rest();
    var status: u8 = 0;
    for (operands) |name| {
        const s = sumPath(ctx, name) catch |err| {
            status = ctx.fail("{s}: {s}", .{ name, applet.errText(err) });
            continue;
        };
        if (mem.eql(u8, name, "-")) {
            try ctx.out.print("{d} {d}\n", .{ s.final(), s.len });
        } else {
            try ctx.out.print("{d} {d} {s}\n", .{ s.final(), s.len, name });
        }
    }
    return status;
}

test "the CRC of known inputs" {
    var s: Crc = .{};
    s.update("abc");
    try std.testing.expectEqual(@as(u32, 1219131554), s.final());
    var e: Crc = .{};
    try std.testing.expectEqual(@as(u32, 4294967295), e.final());
    // fed in pieces
    var t: Crc = .{};
    t.update("a");
    t.update("");
    t.update("bc");
    try std.testing.expectEqual(@as(u32, 1219131554), t.final());
    // zero bytes: 1, 3, 65536, 65537, 300000 of them (the host's cksum)
    const zeros: [300000]u8 = @splat(0);
    const rows = [_][2]u32{ .{ 1, 4215202376 }, .{ 3, 4072462630 }, .{ 65536, 4215202376 }, .{ 65537, 4209397455 }, .{ 300000, 2913298395 } };
    for (rows) |row| {
        var z: Crc = .{};
        z.update(zeros[0..row[0]]);
        try std.testing.expectEqual(row[1], z.final());
    }
}

test "cksum's cases" {
    try @import("casetest.zig").run(@embedFile("testdata/cksum.cases"), &run);
}
