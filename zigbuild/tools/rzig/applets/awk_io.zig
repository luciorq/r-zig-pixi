//! awk's input and commands: an input source (a file, standard input, or
//! the captured output of a command) that gives records by awk's rules
//! for RS, and `runShell`, which runs `sh -c command` for system(),
//! `cmd | getline` and `print | cmd`. The command's output is always
//! captured and written by the caller to the context's streams, so awk
//! works the same when its output is a buffer, a file or the shell's own
//! redirection; the command runs in the context's directory with the
//! context's environment. When the table has an `sh` applet the command
//! runs in this process.
const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;
const Allocator = std.mem.Allocator;
const applet = @import("applet.zig");
const t1io = @import("t1io.zig");
const regex = @import("regex.zig");

pub const RsMode = union(enum) {
    /// RS is "\n" or any one byte.
    char: u8,
    /// RS is "": blank lines separate records.
    paragraph,
    /// RS is longer than one byte: an ERE.
    regex: *const regex.Regex,
};

/// An input of records. Heap-allocated (the file reader points into it).
pub const Src = struct {
    gpa: Allocator,
    t1: t1io.Source = .{},
    is_file: bool = false,
    is_stdin: bool = false,
    data: std.ArrayList(u8) = .empty,
    pos: usize = 0,
    eof: bool = false,
    read_failed: bool = false,
    /// A command's exit status, for close().
    status: i32 = 0,
    buf: []u8 = &.{},
    /// Text mode: a file's or the standard input's CR LF is a line feed (Windows).
    /// A command's captured output (`fromBytes`) is taken as it is, as MSYS2's gawk does.
    text: bool = builtin.os.tag == .windows,
    /// Text mode: the last piece ended in a CR, which is not in `data` yet (`add`).
    held_cr: bool = false,

    pub fn openFile(gpa: Allocator, ctx: *applet.Ctx, name: []const u8) !*Src {
        const s = try gpa.create(Src);
        s.* = .{ .gpa = gpa };
        errdefer gpa.destroy(s);
        s.buf = try gpa.alloc(u8, t1io.buf_size);
        s.is_file = true;
        try s.t1.open(ctx, name, s.buf);
        // a directory opens but cannot be read: say so now
        if (s.t1.file) |f| {
            const st = f.stat(ctx.io) catch null;
            if (st != null and st.?.kind == .directory) {
                s.t1.close(ctx);
                return error.IsDir;
            }
        }
        return s;
    }

    pub fn openStdin(gpa: Allocator, ctx: *applet.Ctx) !*Src {
        const s = try gpa.create(Src);
        s.* = .{ .gpa = gpa, .is_stdin = true };
        s.buf = try gpa.alloc(u8, t1io.buf_size);
        try s.t1.open(ctx, "-", s.buf);
        return s;
    }

    /// An input that is all in memory already (a command's output).
    pub fn fromBytes(gpa: Allocator, bytes: std.ArrayList(u8), status: i32) !*Src {
        const s = try gpa.create(Src);
        s.* = .{ .gpa = gpa, .data = bytes, .eof = true, .status = status };
        return s;
    }

    pub fn close(s: *Src, ctx: *applet.Ctx) void {
        if (s.is_file) s.t1.close(ctx);
        s.data.deinit(s.gpa);
        if (s.buf.len != 0) s.gpa.free(s.buf);
        s.gpa.destroy(s);
    }

    fn fill(s: *Src) void {
        if (s.eof) return;
        const b = (t1io.chunk(s.t1.r) catch {
            s.read_failed = true;
            s.end();
            return;
        }) orelse {
            s.end();
            return;
        };
        s.add(b) catch {
            s.read_failed = true;
            s.end();
            return;
        };
        s.t1.r.toss(b.len);
    }

    /// One more piece of the input. In text mode every CR LF becomes a line feed, as in
    /// MSYS2's gawk and in busybox's awk (`length($0)` of a line a native program
    /// wrote). A CR that ends the piece is kept back until the next piece shows what
    /// follows it: the bytes already in `data` never change, so a reader that has
    /// looked at them need not look again (a CR LF cut by the end of a read merged two
    /// lines before: found by reading, then seen on Windows, 2026-12-21).
    fn add(s: *Src, b: []const u8) Allocator.Error!void {
        try s.data.ensureUnusedCapacity(s.gpa, b.len + 1);
        const start = s.data.items.len;
        if (s.held_cr) s.data.appendAssumeCapacity('\r');
        s.held_cr = false;
        s.data.appendSliceAssumeCapacity(b);
        if (!s.text) return;
        var n = @import("winpath.zig").crlfInPlace(s.data.items, start, start);
        if (n > start and s.data.items[n - 1] == '\r') {
            n -= 1;
            s.held_cr = true;
        }
        s.data.shrinkRetainingCapacity(n);
    }

    /// The input is at its end: a CR kept back was the last byte and stays one.
    fn end(s: *Src) void {
        s.eof = true;
        if (!s.held_cr) return;
        s.held_cr = false;
        s.data.append(s.gpa, '\r') catch {
            s.read_failed = true;
        };
    }

    fn compact(s: *Src) void {
        if (s.pos >= 65536 and s.pos * 2 >= s.data.items.len) {
            const live = s.data.items[s.pos..];
            @memmove(s.data.items[0..live.len], live);
            s.data.shrinkRetainingCapacity(live.len);
            s.pos = 0;
        } else if (s.pos == s.data.items.len and s.pos != 0) {
            s.data.clearRetainingCapacity();
            s.pos = 0;
        }
    }

    /// The next record, without its terminator; the bytes are good until
    /// the next call. null at the end of the input. `scratch` is for the
    /// regex's matches.
    pub fn readRecord(s: *Src, scratch: Allocator, rs: RsMode) !?[]const u8 {
        s.compact();
        switch (rs) {
            .char => |c| return s.readChar(c),
            .paragraph => return s.readParagraph(),
            .regex => |re| return s.readRegex(scratch, re),
        }
    }

    fn readChar(s: *Src, c: u8) ?[]const u8 {
        var scan = s.pos;
        while (true) {
            if (std.mem.indexOfScalarPos(u8, s.data.items, scan, c)) |i| {
                const rec = s.data.items[s.pos..i];
                s.pos = i + 1;
                return rec;
            }
            scan = s.data.items.len;
            if (s.eof) {
                if (s.pos >= s.data.items.len) return null;
                const rec = s.data.items[s.pos..];
                s.pos = s.data.items.len;
                return rec;
            }
            s.fill();
        }
    }

    fn readParagraph(s: *Src) ?[]const u8 {
        while (true) {
            while (s.pos < s.data.items.len and s.data.items[s.pos] == '\n') s.pos += 1;
            if (s.pos < s.data.items.len) break;
            if (s.eof) return null;
            s.fill();
        }
        var scan = s.pos;
        while (true) {
            if (std.mem.indexOfPos(u8, s.data.items, scan, "\n\n")) |i| {
                var j = i;
                while (true) {
                    while (j < s.data.items.len and s.data.items[j] == '\n') j += 1;
                    if (j < s.data.items.len or s.eof) break;
                    s.fill();
                }
                const rec = s.data.items[s.pos..i];
                s.pos = j;
                return rec;
            }
            scan = if (s.data.items.len > s.pos) s.data.items.len - 1 else s.pos;
            if (s.eof) {
                var rec = s.data.items[s.pos..];
                s.pos = s.data.items.len;
                if (rec.len > 0 and rec[rec.len - 1] == '\n') rec = rec[0 .. rec.len - 1];
                return rec;
            }
            s.fill();
        }
    }

    fn readRegex(s: *Src, scratch: Allocator, re: *const regex.Regex) !?[]const u8 {
        outer: while (true) {
            const hay = s.data.items[s.pos..];
            var from: usize = 0;
            while (from <= hay.len) {
                const m = (try regex.search(re, scratch, hay, from, .{})) orelse break;
                if (m.span.end == m.span.start) {
                    from = m.span.start + 1;
                    continue;
                }
                if (!s.eof and m.span.end == hay.len) {
                    s.fill();
                    continue :outer;
                }
                s.pos += m.span.end;
                return hay[0..m.span.start];
            }
            if (s.eof) {
                if (hay.len == 0) return null;
                s.pos = s.data.items.len;
                return hay;
            }
            s.fill();
        }
    }
};

/// An output file, or the input a command will get.
pub const Out = struct {
    gpa: Allocator,
    is_pipe: bool,
    cmd: []const u8 = "",
    file: ?Io.File = null,
    fw: Io.File.Writer = undefined,
    buf: []u8 = &.{},
    data: std.ArrayList(u8) = .empty,
    failed: bool = false,

    pub fn openFile(gpa: Allocator, ctx: *applet.Ctx, name: []const u8, append: bool) !*Out {
        const o = try gpa.create(Out);
        errdefer gpa.destroy(o);
        o.* = .{ .gpa = gpa, .is_pipe = false };
        const f = try ctx.cwd.createFile(ctx.io, ctx.exe(name), .{ .truncate = !append });
        errdefer f.close(ctx.io);
        o.file = f;
        o.buf = try gpa.alloc(u8, 16384);
        const end: ?u64 = if (append) f.length(ctx.io) catch null else null;
        if (end) |e| {
            o.fw = f.writer(ctx.io, o.buf);
            o.fw.pos = e;
        } else o.fw = f.writerStreaming(ctx.io, o.buf);
        return o;
    }

    pub fn openPipe(gpa: Allocator, cmd: []const u8) !*Out {
        const o = try gpa.create(Out);
        o.* = .{ .gpa = gpa, .is_pipe = true, .cmd = cmd };
        return o;
    }

    pub fn write(o: *Out, bytes: []const u8) void {
        if (o.is_pipe) {
            o.data.appendSlice(o.gpa, bytes) catch {
                o.failed = true;
            };
        } else {
            o.fw.interface.writeAll(bytes) catch {
                o.failed = true;
            };
        }
    }

    pub fn flush(o: *Out) void {
        if (!o.is_pipe) o.fw.interface.flush() catch {
            o.failed = true;
        };
    }

    /// Closes a file; false when a write failed.
    pub fn closeFile(o: *Out, ctx: *applet.Ctx) bool {
        o.flush();
        if (o.file) |f| f.close(ctx.io);
        const ok = !o.failed;
        o.gpa.free(o.buf);
        o.gpa.destroy(o);
        return ok;
    }
};

fn feed(io: Io, f: Io.File, data: []const u8) void {
    f.writeStreamingAll(io, data) catch {};
    f.close(io);
}

/// What a command wrote to its standard error, collected on a task of
/// its own so that neither pipe can fill while the other is being read.
const ErrDrain = struct {
    list: std.ArrayList(u8) = .empty,

    fn run(d: *ErrDrain, io: Io, f: Io.File) void {
        const a = std.heap.page_allocator;
        var rbuf: [4096]u8 = undefined;
        var fr = f.readerStreaming(io, &rbuf);
        while (true) {
            const b = (t1io.chunk(&fr.interface) catch break) orelse break;
            d.list.appendSlice(a, b) catch break;
            fr.interface.toss(b.len);
        }
        f.close(io);
    }
};

fn statusOf(term: std.process.Child.Term) i32 {
    return switch (term) {
        .exited => |code| code,
        .signal => |sig| 256 + @as(i32, @intCast(@backingInt(sig))),
        .stopped, .unknown => 255,
    };
}

/// Runs `sh -c cmd`. `input`, when given, is what the command reads
/// (otherwise it shares the context's standard input); its output is
/// appended to `capture`, or written to the context's output when
/// `capture` is null. Returns the exit status (127 when there is no sh).
pub fn runShell(ctx: *applet.Ctx, gpa: Allocator, cmd: []const u8, input: ?[]const u8, capture: ?*std.ArrayList(u8)) !i32 {
    if (ctx.find("sh")) |e| {
        var sub = ctx.*;
        sub.name = "sh";
        var rd: Io.Reader = .fixed(input orelse "");
        if (input != null) sub.in = &rd;
        var aw: Io.Writer.Allocating = .init(gpa);
        defer aw.deinit();
        if (capture != null) sub.out = &aw.writer;
        const st = try e.run(&sub, &.{ "-c", cmd });
        if (capture) |c| try c.appendSlice(gpa, aw.written());
        return st;
    }
    ctx.out.flush() catch {};
    ctx.err.flush() catch {};
    var child = std.process.spawn(ctx.io, .{
        .argv = &.{ "sh", "-c", cmd },
        .environ_map = ctx.env,
        .cwd = .{ .dir = ctx.cwd },
        .stdin = if (input != null) .pipe else .inherit,
        .stdout = .pipe,
        .stderr = .pipe,
    }) catch |err| {
        ctx.warn("cannot run sh: {s}", .{applet.errText(err)});
        return 127;
    };
    var grp: Io.Group = .init;
    var drain: ErrDrain = .{};
    defer drain.list.deinit(std.heap.page_allocator);
    // without concurrency standard error is read after standard output
    var late_err: ?Io.File = null;
    {
        const ef = child.stderr.?;
        child.stderr = null;
        grp.concurrent(ctx.io, ErrDrain.run, .{ &drain, ctx.io, ef }) catch {
            late_err = ef;
        };
    }
    if (input) |data| {
        const f = child.stdin.?;
        child.stdin = null;
        grp.concurrent(ctx.io, feed, .{ ctx.io, f, data }) catch feed(ctx.io, f, data);
    }
    var sink: std.ArrayList(u8) = .empty;
    defer sink.deinit(gpa);
    const out_list: *std.ArrayList(u8) = capture orelse &sink;
    var rbuf: [4096]u8 = undefined;
    var fr = child.stdout.?.readerStreaming(ctx.io, &rbuf);
    while (true) {
        const b = (t1io.chunk(&fr.interface) catch break) orelse break;
        try out_list.appendSlice(gpa, b);
        fr.interface.toss(b.len);
    }
    if (late_err) |ef| drain.run(ctx.io, ef);
    grp.await(ctx.io) catch {};
    const term = try child.wait(ctx.io);
    if (capture == null) try ctx.out.writeAll(sink.items);
    if (drain.list.items.len > 0) {
        ctx.out.flush() catch {};
        try ctx.err.writeAll(drain.list.items);
    }
    return statusOf(term);
}

const testing = std.testing;

test "records by char, paragraph and regex" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var bytes: std.ArrayList(u8) = .empty;
    try bytes.appendSlice(arena, "a b\nc\n\n\n\nd\n\n");
    const s = try Src.fromBytes(arena, bytes, 0);
    try testing.expectEqualStrings("a b\nc", (try s.readRecord(arena, .paragraph)).?);
    try testing.expectEqualStrings("d", (try s.readRecord(arena, .paragraph)).?);
    try testing.expectEqual(@as(?[]const u8, null), try s.readRecord(arena, .paragraph));
    var b2: std.ArrayList(u8) = .empty;
    try b2.appendSlice(arena, "a;b;;c");
    const s2 = try Src.fromBytes(arena, b2, 0);
    try testing.expectEqualStrings("a", (try s2.readRecord(arena, .{ .char = ';' })).?);
    try testing.expectEqualStrings("b", (try s2.readRecord(arena, .{ .char = ';' })).?);
    try testing.expectEqualStrings("", (try s2.readRecord(arena, .{ .char = ';' })).?);
    try testing.expectEqualStrings("c", (try s2.readRecord(arena, .{ .char = ';' })).?);
    try testing.expectEqual(@as(?[]const u8, null), try s2.readRecord(arena, .{ .char = ';' }));
    var b3: std.ArrayList(u8) = .empty;
    try b3.appendSlice(arena, "a1b22c\n");
    const s3 = try Src.fromBytes(arena, b3, 0);
    const re = try regex.compile(arena, "[0-9]+", .{ .extended = true });
    try testing.expectEqualStrings("a", (try s3.readRecord(arena, .{ .regex = &re })).?);
    try testing.expectEqualStrings("b", (try s3.readRecord(arena, .{ .regex = &re })).?);
    try testing.expectEqualStrings("c\n", (try s3.readRecord(arena, .{ .regex = &re })).?);
}

test "text mode: CR LF in pieces, a CR at a piece's end is kept back" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const whole = "a\r\nb\r\n\r\n\r\nc\rd\r\r\ne\r";
    const want = "a\nb\n\n\nc\rd\r\ne\r";
    // every cut of the text into three pieces (empty ones too) gives the same bytes
    for (0..whole.len + 1) |i| for (i..whole.len + 1) |j| {
        inline for (.{ true, false }) |text| {
            var s: Src = .{ .gpa = arena, .text = text };
            for ([_][]const u8{ whole[0..i], whole[i..j], whole[j..] }) |piece| {
                const before = try arena.dupe(u8, s.data.items);
                try s.add(piece);
                // what a reader has seen stays as it was
                try testing.expectEqualStrings(before, s.data.items[0..before.len]);
            }
            s.end();
            try testing.expect(s.eof and !s.held_cr and !s.read_failed);
            try testing.expectEqualStrings(if (text) want else whole, s.data.items);
        }
    };
}

test "text mode: a CR LF file longer than one read, by lines and by paragraphs" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var env: std.process.Environ.Map = .init(arena);
    var in: Io.Reader = .fixed("");
    var out: Io.Writer.Allocating = .init(arena);
    var err: Io.Writer.Allocating = .init(arena);
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var ctx: applet.Ctx = .{ .io = testing.io, .arena = arena, .env = &env, .name = "awk", .in = &in, .out = &out.writer, .err = &err.writer, .cwd = tmp.dir, .table = &.{} };
    // lines of 7, 8 and 9 bytes and a CR LF: whatever the size of a read is, some read
    // ends between a CR and its line feed
    var lines: std.ArrayList(u8) = .empty;
    var pars: std.ArrayList(u8) = .empty;
    const n = 9000;
    for (0..n) |k| {
        try lines.appendSlice(arena, "abcdefghi"[0 .. 7 + k % 3]);
        try lines.appendSlice(arena, "\r\n");
        try pars.appendSlice(arena, "xyz"[0 .. 1 + k % 3]);
        try pars.appendSlice(arena, "\r\n\r\n");
    }
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "lines", .data = lines.items });
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "pars", .data = pars.items });
    {
        const s = try Src.openFile(arena, &ctx, "lines");
        defer s.close(&ctx);
        s.text = true;
        var k: usize = 0;
        var held: usize = 0;
        while (try s.readRecord(arena, .{ .char = '\n' })) |rec| : (k += 1) {
            try testing.expectEqualStrings("abcdefghi"[0 .. 7 + k % 3], rec);
            if (s.held_cr) held += 1;
        }
        try testing.expectEqual(@as(usize, n), k);
        // the test met what it is for: a read that ended in a CR
        try testing.expect(held > 0);
    }
    {
        const s = try Src.openFile(arena, &ctx, "pars");
        defer s.close(&ctx);
        s.text = true;
        var k: usize = 0;
        var held: usize = 0;
        while (try s.readRecord(arena, .paragraph)) |rec| : (k += 1) {
            try testing.expectEqualStrings("xyz"[0 .. 1 + k % 3], rec);
            if (s.held_cr) held += 1;
        }
        try testing.expectEqual(@as(usize, n), k);
        try testing.expect(held > 0);
    }
    {
        // not text: the bytes as they are
        const s = try Src.openFile(arena, &ctx, "lines");
        defer s.close(&ctx);
        s.text = false;
        const rec = (try s.readRecord(arena, .{ .char = '\n' })).?;
        try testing.expectEqualStrings("abcdefg\r", rec);
    }
}
