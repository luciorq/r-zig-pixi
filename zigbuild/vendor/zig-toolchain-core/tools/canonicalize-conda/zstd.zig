//! libzstd's streaming API, as the reference's compression.zstd uses it:
//! a decoder for every frame of a stream, and an encoder with level 19,
//! a checksum and nb_workers 4, fed with ZSTD_e_continue and closed with
//! ZSTD_e_end (the bytes do not depend on how the input is split, but a
//! first call that already ends the frame writes the content size into
//! the frame header, which the reference never does).
//!
//! The declarations are libzstd's stable ABI (zstd.h), linked from a
//! static libzstd built with ZSTD_MULTITHREAD_SUPPORT (zig-zstd).
const std = @import("std");

const InBuffer = extern struct { src: ?*const anyopaque, size: usize, pos: usize };
const OutBuffer = extern struct { dst: ?*anyopaque, size: usize, pos: usize };
const CCtx = opaque {};
const DCtx = opaque {};

extern fn ZSTD_versionNumber() c_uint;
extern fn ZSTD_isError(code: usize) c_uint;
extern fn ZSTD_getErrorName(code: usize) [*:0]const u8;
extern fn ZSTD_createCCtx() ?*CCtx;
extern fn ZSTD_freeCCtx(cctx: ?*CCtx) usize;
extern fn ZSTD_CCtx_setParameter(cctx: *CCtx, param: c_int, value: c_int) usize;
extern fn ZSTD_compressStream2(cctx: *CCtx, output: *OutBuffer, input: *InBuffer, end_op: c_int) usize;
extern fn ZSTD_CStreamOutSize() usize;
extern fn ZSTD_createDCtx() ?*DCtx;
extern fn ZSTD_freeDCtx(dctx: ?*DCtx) usize;
extern fn ZSTD_decompressStream(dctx: *DCtx, output: *OutBuffer, input: *InBuffer) usize;
extern fn ZSTD_DStreamInSize() usize;
extern fn ZSTD_DStreamOutSize() usize;

// zstd.h: ZSTD_cParameter and ZSTD_EndDirective
const c_compression_level = 100;
const c_checksum_flag = 201;
const c_nb_workers = 400;
const e_continue = 0;
const e_end = 2;

pub const level = 19;
pub const nb_workers = 4;

pub const Error = error{ Zstd, OutOfMemory };

/// "1.5.7" for libzstd 1.5.7
pub fn version(buf: *[16]u8) []const u8 {
    const v = ZSTD_versionNumber();
    return std.fmt.bufPrint(buf, "{d}.{d}.{d}", .{ v / 10000, v / 100 % 100, v % 100 }) catch unreachable;
}

fn check(code: usize, what: []const u8) Error!usize {
    if (ZSTD_isError(code) != 0) {
        std.debug.print("canonicalize-conda: zstd {s}: {s}\n", .{ what, std.mem.span(ZSTD_getErrorName(code)) });
        return error.Zstd;
    }
    return code;
}

/// Something that takes bytes (the zip entry being written).
pub const Sink = struct {
    ctx: *anyopaque,
    writeFn: *const fn (ctx: *anyopaque, bytes: []const u8) anyerror!void,

    pub fn write(s: Sink, bytes: []const u8) anyerror!void {
        return s.writeFn(s.ctx, bytes);
    }
};

/// Something that gives bytes: returns how many it put in buf, 0 at its end.
pub const Source = struct {
    ctx: *anyopaque,
    readFn: *const fn (ctx: *anyopaque, buf: []u8) anyerror!usize,

    pub fn read(s: Source, buf: []u8) anyerror!usize {
        return s.readFn(s.ctx, buf);
    }
};

pub const Encoder = struct {
    cctx: *CCtx,
    out: []u8,
    sink: Sink,

    pub fn init(gpa: std.mem.Allocator, sink: Sink) !Encoder {
        const cctx = ZSTD_createCCtx() orelse return error.OutOfMemory;
        errdefer _ = ZSTD_freeCCtx(cctx);
        _ = try check(ZSTD_CCtx_setParameter(cctx, c_compression_level, level), "compression level");
        _ = try check(ZSTD_CCtx_setParameter(cctx, c_checksum_flag, 1), "checksum flag");
        // fails when libzstd was built without ZSTD_MULTITHREAD_SUPPORT,
        // whose single-threaded framing gives other bytes
        _ = try check(ZSTD_CCtx_setParameter(cctx, c_nb_workers, nb_workers), "nb_workers (libzstd needs multithread support)");
        return .{ .cctx = cctx, .out = try gpa.alloc(u8, ZSTD_CStreamOutSize()), .sink = sink };
    }

    pub fn deinit(e: *Encoder, gpa: std.mem.Allocator) void {
        _ = ZSTD_freeCCtx(e.cctx);
        gpa.free(e.out);
    }

    pub fn write(e: *Encoder, bytes: []const u8) !void {
        var in: InBuffer = .{ .src = bytes.ptr, .size = bytes.len, .pos = 0 };
        while (in.pos < in.size) {
            var out: OutBuffer = .{ .dst = e.out.ptr, .size = e.out.len, .pos = 0 };
            _ = try check(ZSTD_compressStream2(e.cctx, &out, &in, e_continue), "compress");
            if (out.pos > 0) try e.sink.write(e.out[0..out.pos]);
        }
    }

    /// ends the frame
    pub fn finish(e: *Encoder) !void {
        var in: InBuffer = .{ .src = null, .size = 0, .pos = 0 };
        while (true) {
            var out: OutBuffer = .{ .dst = e.out.ptr, .size = e.out.len, .pos = 0 };
            const left = try check(ZSTD_compressStream2(e.cctx, &out, &in, e_end), "compress end");
            if (out.pos > 0) try e.sink.write(e.out[0..out.pos]);
            if (left == 0) break;
        }
    }
};

/// The content of every frame of a zstd stream, in order.
pub const Decoder = struct {
    dctx: *DCtx,
    in_buf: []u8,
    in: InBuffer,
    out_buf: []u8,
    out_pos: usize = 0,
    out_len: usize = 0,
    src: Source,
    src_done: bool = false,
    /// libzstd's last return: 0 when the last frame is complete
    frame_left: usize = 0,
    started: bool = false,

    pub fn init(gpa: std.mem.Allocator, src: Source) !Decoder {
        const dctx = ZSTD_createDCtx() orelse return error.OutOfMemory;
        errdefer _ = ZSTD_freeDCtx(dctx);
        const in_buf = try gpa.alloc(u8, ZSTD_DStreamInSize());
        errdefer gpa.free(in_buf);
        return .{
            .dctx = dctx,
            .in_buf = in_buf,
            .in = .{ .src = in_buf.ptr, .size = 0, .pos = 0 },
            .out_buf = try gpa.alloc(u8, ZSTD_DStreamOutSize()),
            .src = src,
        };
    }

    pub fn deinit(d: *Decoder, gpa: std.mem.Allocator) void {
        _ = ZSTD_freeDCtx(d.dctx);
        gpa.free(d.in_buf);
        gpa.free(d.out_buf);
    }

    /// Up to buf.len bytes; 0 at the end of the stream. A stream that
    /// stops inside a frame is an error, as in the reference.
    pub fn read(d: *Decoder, buf: []u8) !usize {
        while (d.out_pos == d.out_len) {
            if (d.in.pos == d.in.size) {
                if (!d.src_done) {
                    const n = try d.src.read(d.in_buf);
                    if (n == 0) d.src_done = true;
                    d.in = .{ .src = d.in_buf.ptr, .size = n, .pos = 0 };
                }
                if (d.src_done and d.in.pos == d.in.size) {
                    if (!d.started or d.frame_left != 0) {
                        std.debug.print("canonicalize-conda: zstd stream ends before the end of its frame\n", .{});
                        return error.Zstd;
                    }
                    return 0;
                }
            }
            var out: OutBuffer = .{ .dst = d.out_buf.ptr, .size = d.out_buf.len, .pos = 0 };
            d.frame_left = try check(ZSTD_decompressStream(d.dctx, &out, &d.in), "decompress");
            d.started = true;
            d.out_pos = 0;
            d.out_len = out.pos;
        }
        const n = @min(buf.len, d.out_len - d.out_pos);
        @memcpy(buf[0..n], d.out_buf[d.out_pos..][0..n]);
        d.out_pos += n;
        return n;
    }
};
