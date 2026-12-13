//! rzig's own writes to its stdout and stderr: what nm and objdump list,
//! the command lines it echoes, its messages and `--version` lines.
//!
//! On Windows, not through std's File.writeStreamingAll. zig 0.17's
//! blocking write (std/Io/Threaded.zig, fileWriteStreamingWindows) takes
//! NtWriteFile's STATUS_PENDING for unreachable ("wrong File nonblocking
//! flag"), and MSYS2's pipes are overlapped handles: a write larger than
//! the pipe's buffer returns PENDING, and rzig panicked. winshlib.mk's
//! `$(NM) $(OBJECTS) | sed ... >> tmp.def` did so for a C++ package (Rcpp's
//! objects list over 64 KiB): the .def came out empty, lld exported
//! every symbol, and the make path's DLL differed from rzig build's
//! (pkg-parity on kappa, 2026-11-10). A small listing fit in the buffer,
//! so cli, digest and quadprog passed.
//!
//! This does what kernel32's WriteFile does without an OVERLAPPED: on
//! PENDING, wait on the handle, then read the status block. Elsewhere it is
//! std's writeStreamingAll.
const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;

pub const Error = error{WriteFailed};

/// All of `bytes` to `file` (stdout or stderr).
pub fn writeAll(io: Io, file: Io.File, bytes: []const u8) Error!void {
    if (builtin.os.tag != .windows) return file.writeStreamingAll(io, bytes) catch error.WriteFailed;
    return writeTrying(bytes, file.handle, ntWrite);
}

/// How many times in a row writeAll tries a write that failed before it
/// gives up. On a hosted Windows runner a compile's two trace lines in a
/// row were lost, its earlier ones in the log, while 32 processes x 200
/// lines on one inherited log handle lost none on the VM, through bash
/// or R's system() (b18 T5; b15-release F75 lost one line the same way).
/// Ctx.warn drops a failed write, so its status is unknown; a write tried
/// again costs nothing when the first one succeeds.
pub const tries = 3;

/// `bytes` through `piece`, which writes a prefix of what it is given and
/// returns its length, or null when the write failed: a failed write is
/// tried again, `tries` times in a row at most.
fn writeTrying(bytes: []const u8, context: anytype, comptime piece: fn (@TypeOf(context), []const u8) ?usize) Error!void {
    var rest = bytes;
    var failed: usize = 0;
    while (rest.len > 0) {
        const n = piece(context, rest) orelse 0;
        if (n == 0) {
            failed += 1;
            if (failed == tries) return error.WriteFailed;
            continue;
        }
        failed = 0;
        rest = rest[@min(n, rest.len)..];
    }
}

/// One NtWriteFile of a prefix of `bytes`: what it wrote, or null.
fn ntWrite(handle: std.os.windows.HANDLE, bytes: []const u8) ?usize {
    const w = std.os.windows;
    var iosb: w.IO_STATUS_BLOCK = undefined;
    const len: w.ULONG = @intCast(@min(bytes.len, 1 << 30));
    var status = w.ntdll.NtWriteFile(handle, null, null, null, &iosb, bytes.ptr, len, null, null);
    if (status == .PENDING) {
        _ = w.ntdll.NtWaitForSingleObject(handle, .FALSE, null);
        status = iosb.u.Status;
    }
    if (status != .SUCCESS) return null;
    return iosb.Information;
}

/// A buffered Io.Writer on `file` whose drain is writeAll.
pub const Writer = struct {
    io: Io,
    file: Io.File,
    interface: Io.Writer,

    pub fn init(io: Io, file: Io.File, buffer: []u8) Writer {
        return .{ .io = io, .file = file, .interface = .{ .vtable = &.{ .drain = drain }, .buffer = buffer } };
    }

    fn drain(iw: *Io.Writer, data: []const []const u8, splat: usize) Io.Writer.Error!usize {
        const self: *Writer = @alignCast(@fieldParentPtr("interface", iw));
        try writeAll(self.io, self.file, iw.buffered());
        iw.end = 0;
        var n: usize = 0;
        for (data[0 .. data.len - 1]) |d| {
            try writeAll(self.io, self.file, d);
            n += d.len;
        }
        const last = data[data.len - 1];
        for (0..splat) |_| try writeAll(self.io, self.file, last);
        return n + last.len * splat;
    }
};

test "Writer: buffer, then each slice, the last one splat times" {
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const f = try tmp.dir.createFile(io, "out", .{});
    var buf: [4]u8 = undefined;
    var w: Writer = .init(io, f, &buf);
    try w.interface.writeAll("ab");
    try w.interface.writeAll("cdefgh"); // over the buffer: drain
    var parts = [_][]const u8{ "1", "xy" };
    try w.interface.writeSplatAll(&parts, 3);
    try w.interface.flush();
    f.close(io);
    var rbuf: [64]u8 = undefined;
    const got = try tmp.dir.readFile(io, "out", &rbuf);
    try std.testing.expectEqualStrings("abcdefgh1xyxyxy", got);
}

test "writeAll's tries: a failed write again, up to `tries` in a row (b18 T5)" {
    const Fake = struct {
        /// failures to give before each success; written bytes collected
        fail_first: usize,
        failed: usize = 0,
        out: [16]u8 = undefined,
        len: usize = 0,
        fn piece(self: *@This(), b: []const u8) ?usize {
            if (self.failed < self.fail_first) {
                self.failed += 1;
                return null;
            }
            self.failed = 0;
            const n = @min(b.len, 2); // two bytes a write
            @memcpy(self.out[self.len..][0..n], b[0..n]);
            self.len += n;
            return n;
        }
    };
    var ok: Fake = .{ .fail_first = tries - 1 };
    try writeTrying("abcde", &ok, Fake.piece);
    try std.testing.expectEqualStrings("abcde", ok.out[0..ok.len]);
    var bad: Fake = .{ .fail_first = tries };
    try std.testing.expectError(error.WriteFailed, writeTrying("abcde", &bad, Fake.piece));
    try std.testing.expectEqual(0, bad.len);
}
