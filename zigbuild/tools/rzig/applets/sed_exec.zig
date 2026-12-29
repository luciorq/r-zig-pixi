//! The sed applet's engine: runs a parsed `Program` (sed_cmd.zig) over
//! the input files, GNU sed's way where POSIX leaves room.
//!
//! The things scripts depend on, all as GNU does them:
//!
//!   * A line without its last newline is printed without it, and the
//!     newline is put in only when something is written to the same output
//!     after it. The state travels with the pattern space and the hold
//!     space (`x`, `g`, `h`, `G`, `H` copy it), as GNU keeps it.
//!   * `n` and `N` with no next line end the cycle as the script's end
//!     does (the pattern space is printed unless -n) and sed stops when
//!     there is no input left. With `-s` or `-i` "no next line" means the
//!     end of the current file, and the next file goes on.
//!   * `a`, `r` and `R` queue their output for the end of the cycle, or
//!     for the next time a line is read (`n`, `N`); `i` writes at once;
//!     `c` in a range prints at the range's last line only; `D` restarts
//!     the cycle without reading and without flushing the queue.
//!   * `t` and `T` see substitutions since the last line was read (`n` and
//!     `N` count) or since the last `t` or `T` that jumped.
//!   * With `-s` and `-i` every file is a stream of its own: line numbers,
//!     ranges, `0,/RE/`, the hold space and `R`'s files start again.
//!   * `w /dev/stdout` and `/dev/stderr` are the applet's own streams; an
//!     `r /dev/stdin` reads what is left of ctx.in.
//!
//! Input is read a line at a time with one line of look-ahead (for `$`),
//! so `sed 5q` ends without reading a whole stream. `-i` writes
//! `<file>.sedtmpN` in the file's directory, gives it the file's mode and
//! renames it over the file (the original first to the backup name when
//! there is a suffix). On Windows a read-only file is edited all the same
//! (the attribute is lifted for the renames and put back on the result and
//! the backup).
const std = @import("std");
const Io = std.Io;
const mem = std.mem;
const Allocator = mem.Allocator;
const applet = @import("applet.zig");
const regex = @import("regex.zig");
const cmd = @import("sed_cmd.zig");
const t1io = @import("t1io.zig");
const fsmode = @import("fsmode.zig");

pub const Config = struct {
    quiet: bool = false,
    separate: bool = false,
    in_place: bool = false,
    /// The backup suffix of -i (empty: no backup); `*` in it stands for
    /// the file's name.
    suffix: []const u8 = "",
    /// The line terminator: newline, or NUL with -z.
    delim: u8 = '\n',
    /// The width of `l` (-l N); 0 never wraps.
    line_len: u64 = 70,
    /// -u: the output is flushed after every cycle.
    unbuffered: bool = false,
    files: []const []const u8 = &.{},
};

/// An error the engine has reported itself (the message is out already);
/// `Exec.exit_code` says the status.
pub const Fatal = error{Fatal};

/// An output stream and whether the last line written to it lacked its
/// newline.
const Sink = struct {
    w: *Io.Writer,
    delim: u8,
    missing: bool = false,

    fn fix(s: *Sink) Io.Writer.Error!void {
        if (s.missing) {
            try s.w.writeByte(s.delim);
            s.missing = false;
        }
    }

    /// Bytes as they are, after the newline a short line owes.
    fn raw(s: *Sink, bytes: []const u8) Io.Writer.Error!void {
        try s.fix();
        try s.w.writeAll(bytes);
    }

    /// A line; its terminator only when it had one.
    fn line(s: *Sink, bytes: []const u8, terminated: bool) Io.Writer.Error!void {
        try s.fix();
        try s.w.writeAll(bytes);
        if (terminated) try s.w.writeByte(s.delim) else s.missing = true;
    }
};

const OutFile = struct {
    name: []const u8,
    sink: *Sink,
    file: ?Io.File = null,
    fw: Io.File.Writer = undefined,
};

const Append = union(enum) {
    /// Text of `a`, or a line of `R` (as read, its terminator included).
    text: []const u8,
    /// A file `r` copies.
    file: []const u8,
};

const RFile = struct { name: []const u8, data: []const u8, off: usize };

/// The input files, a line at a time with a line of look-ahead.
const Input = struct {
    ctx: *applet.Ctx,
    files: []const []const u8,
    separate: bool,
    in_place: bool,
    delim: u8,
    buf: []u8,
    next_file: usize = 0,
    src: t1io.Source = .{},
    is_open: bool = false,
    lines: t1io.Lines = undefined,
    look: std.ArrayList(u8) = .empty,
    look_term: bool = true,
    have_look: bool = false,
    cur_name: []const u8 = "-",
    look_name: []const u8 = "-",
    /// 0, 2 when a file could not be read, 4 for the graver failures.
    status: u8 = 0,

    /// Opens the next readable file; false when there is none.
    fn openNext(self: *Input) !bool {
        const ctx = self.ctx;
        while (self.next_file < self.files.len) {
            const name = self.files[self.next_file];
            self.next_file += 1;
            if (self.in_place) {
                const st = ctx.cwd.statFile(ctx.io, ctx.exe(name), .{}) catch |e| {
                    ctx.warn("can't read {s}: {s}", .{ name, applet.errText(e) });
                    self.status = 2;
                    continue;
                };
                if (st.kind != .file) {
                    ctx.warn("couldn't edit {s}: not a regular file", .{name});
                    // GNU stops here: the files after it are not touched.
                    self.status = 4;
                    self.next_file = self.files.len;
                    continue;
                }
            }
            self.src.open(ctx, name, self.buf) catch |e| {
                ctx.warn("can't read {s}: {s}", .{ name, applet.errText(e) });
                self.status = 2;
                continue;
            };
            self.is_open = true;
            self.cur_name = name;
            self.lines = .{ .r = self.src.r, .delim = self.delim };
            return true;
        }
        return false;
    }

    /// What the next `lines.next` would drop from the reader, dropped
    /// now: before something else reads the same reader (`r /dev/stdin`).
    fn release(self: *Input) void {
        if (self.is_open and self.lines.used != 0) {
            self.lines.r.toss(self.lines.used);
            self.lines.used = 0;
        }
    }

    fn closeCur(self: *Input) void {
        if (self.is_open) self.src.close(self.ctx);
        self.is_open = false;
    }

    /// Whether a next line exists (it is read ahead into `look`): in
    /// the whole input, or in the current file when the files are separate.
    fn fill(self: *Input) !bool {
        if (self.have_look) return true;
        while (true) {
            if (!self.is_open) {
                if (self.separate) return false;
                if (!try self.openNext()) return false;
            }
            const got = self.lines.next(self.ctx.arena) catch |e| switch (e) {
                error.ReadFailed => {
                    self.ctx.warn("read error on {s}: {s}", .{ self.cur_name, applet.errText(self.src.readError()) });
                    self.status = 4;
                    return error.Fatal;
                },
                else => |x| return x,
            };
            if (got) |l| {
                self.look.clearRetainingCapacity();
                // Windows: a line that ended in CR LF is read without the CR (text, as
                // MSYS2's sed and busybox's read it); not with -z, not a last line cut short
                const text = if (l.terminated and self.delim == '\n') @import("winpath.zig").textLine(l.text) else l.text;
                try self.look.appendSlice(self.ctx.arena, text);
                self.look_term = l.terminated;
                self.look_name = self.cur_name;
                self.have_look = true;
                return true;
            }
            self.closeCur();
            if (self.separate) return false;
        }
    }
};

/// The state the case conversions of a replacement carry.
const Case = enum { none, upper, lower };

pub const Exec = struct {
    ctx: *applet.Ctx,
    prog: cmd.Program,
    cfg: Config,
    input: Input,
    ps: std.ArrayList(u8) = .empty,
    /// The pattern space is `ps.items[ps_off..]`: `D` takes its front off
    /// by moving this, not the bytes (a `$!N;P;D` window stays cheap).
    ps_off: usize = 0,
    ps_term: bool = true,
    hs: std.ArrayList(u8) = .empty,
    hs_term: bool = true,
    tmp: std.ArrayList(u8) = .empty,
    line_no: u64 = 0,
    line_name: []const u8 = "-",
    replaced: bool = false,
    last_re: ?*cmd.Re = null,
    appends: std.ArrayList(Append) = .empty,
    rfiles: std.ArrayList(RFile) = .empty,
    outs: []OutFile = &.{},
    stdout_sink: Sink,
    /// `w /dev/stdout` is a stream of its own for the missing newline: a
    /// short last line written both ways comes out twice with no newline
    /// between, as GNU does.
    wstdout_sink: Sink,
    stderr_sink: Sink,
    /// Where the pattern space goes: the standard output, or with -i the
    /// file being rewritten.
    out: *Sink,
    file_sink: Sink,
    scratch: std.heap.ArenaAllocator,
    /// -i: the temporary file now being written and the file it replaces.
    ip_file: ?Io.File = null,
    ip_fw: Io.File.Writer = undefined,
    ip_buf: []u8 = &.{},
    ip_tmp: []const u8 = "",
    ip_name: []const u8 = "",
    quit_code: ?u8 = null,
    exit_code: u8 = 0,

    pub fn init(ctx: *applet.Ctx, prog: cmd.Program, cfg: Config) !*Exec {
        const e = try ctx.arena.create(Exec);
        e.* = .{
            .ctx = ctx,
            .prog = prog,
            .cfg = cfg,
            .input = .{
                .ctx = ctx,
                .files = cfg.files,
                .separate = cfg.separate or cfg.in_place,
                .in_place = cfg.in_place,
                .delim = cfg.delim,
                .buf = try ctx.arena.alloc(u8, t1io.buf_size),
            },
            .stdout_sink = .{ .w = ctx.out, .delim = cfg.delim },
            .wstdout_sink = .{ .w = ctx.out, .delim = cfg.delim },
            .stderr_sink = .{ .w = ctx.err, .delim = cfg.delim },
            .out = undefined,
            .file_sink = .{ .w = undefined, .delim = cfg.delim },
            .scratch = .init(ctx.arena),
        };
        e.out = &e.stdout_sink;
        return e;
    }

    fn fatal(e: *Exec, code: u8, comptime fmt: []const u8, args: anytype) Fatal {
        e.ctx.warn(fmt, args);
        e.exit_code = code;
        return error.Fatal;
    }

    /// Runs the program: the exit status.
    pub fn run(e: *Exec) !u8 {
        const ctx = e.ctx;
        defer e.closeOuts();
        defer ctx.out.flush() catch {};
        e.resetPerFile();
        e.openOuts() catch |err| switch (err) {
            error.Fatal => return e.exit_code,
            else => return err,
        };
        e.loop() catch |err| switch (err) {
            error.Fatal => {
                e.abortInPlace();
                return if (e.exit_code != 0) e.exit_code else e.input.status;
            },
            else => return err,
        };
        e.endFile() catch |err| switch (err) {
            error.Fatal => return e.exit_code,
            else => return err,
        };
        if (e.quit_code) |q| if (q != 0) return q;
        return e.input.status;
    }

    fn loop(e: *Exec) !void {
        while (try e.readLine(true)) {
            try e.cycle();
            if (e.cfg.unbuffered) try e.ctx.out.flush();
            if (e.quit_code != null) return;
        }
    }

    // ---- input ----------------------------------------------------------

    /// The next line into the pattern space (replacing it, or appended
    /// after a delimiter); false at the end of the input.
    fn readLine(e: *Exec, replace: bool) !bool {
        try e.flushAppends();
        e.replaced = false;
        const inp = &e.input;
        while (true) {
            if (try inp.fill()) break;
            if (!inp.separate) return false;
            try e.endFile();
            if (!try inp.openNext()) return false;
            try e.beginFile();
        }
        if (replace) {
            e.ps.clearRetainingCapacity();
            e.ps_off = 0;
        } else {
            try e.ps.append(e.ctx.arena, e.cfg.delim);
        }
        try e.ps.appendSlice(e.ctx.arena, inp.look.items);
        e.ps_term = inp.look_term;
        e.line_name = inp.look_name;
        inp.have_look = false;
        e.line_no += 1;
        return true;
    }

    fn psItems(e: *const Exec) []u8 {
        return e.ps.items[e.ps_off..];
    }

    /// Moves the pattern space to the front of its buffer.
    fn compact(e: *Exec) void {
        if (e.ps_off == 0) return;
        const live = e.ps.items[e.ps_off..];
        @memmove(e.ps.items[0..live.len], live);
        e.ps.shrinkRetainingCapacity(live.len);
        e.ps_off = 0;
    }

    fn hasNext(e: *Exec) !bool {
        return e.input.fill();
    }

    fn isLast(e: *Exec) !bool {
        return !(try e.input.fill());
    }

    // ---- files: -s and -i -------------------------------------------------

    /// A new file of a separate stream starts: what belongs to a file
    /// begins again, and with -i the output goes to a temporary file.
    fn resetPerFile(e: *Exec) void {
        e.line_no = 0;
        e.hs.clearRetainingCapacity();
        e.hs_term = true;
        for (e.prog.cmds) |*c| {
            c.active = if (c.a1) |a| a.kind == .zero else false;
            c.end_line = 0;
        }
        for (e.rfiles.items) |*r| r.off = 0;
    }

    fn beginFile(e: *Exec) !void {
        e.resetPerFile();
        if (!e.cfg.in_place) return;
        const ctx = e.ctx;
        const name = e.input.cur_name;
        var n: usize = 0;
        while (true) : (n += 1) {
            const tmp = try std.fmt.allocPrint(ctx.arena, "{s}.sedtmp{d}", .{ name, n });
            const f = ctx.cwd.createFile(ctx.io, tmp, .{ .exclusive = true }) catch |err| switch (err) {
                error.PathAlreadyExists => continue,
                else => return e.fatal(4, "couldn't open temporary file {s}: {s}", .{ tmp, applet.errText(err) }),
            };
            e.ip_file = f;
            e.ip_tmp = tmp;
            e.ip_name = name;
            if (e.ip_buf.len == 0) e.ip_buf = try ctx.arena.alloc(u8, t1io.buf_size);
            e.ip_fw = f.writerStreaming(ctx.io, e.ip_buf);
            e.file_sink = .{ .w = &e.ip_fw.interface, .delim = e.cfg.delim };
            e.out = &e.file_sink;
            return;
        }
    }

    /// The file just finished: with -i it replaces the original.
    fn endFile(e: *Exec) !void {
        const f = e.ip_file orelse return;
        const ctx = e.ctx;
        e.ip_file = null;
        e.out = &e.stdout_sink;
        e.ip_fw.interface.flush() catch {
            f.close(ctx.io);
            ctx.cwd.deleteFile(ctx.io, e.ip_tmp) catch {};
            return e.fatal(4, "couldn't write to {s}: {s}", .{ e.ip_tmp, applet.errText(e.ip_fw.err orelse error.InputOutput) });
        };
        f.close(ctx.io);
        const name = e.ip_name;
        // Windows (fsmode.exeFile): `sed -i X prog` read `prog.exe` when that is all there is; as under
        // MSYS2 the result is the file `prog`, and `prog.exe` is what a backup takes
        const orig = ctx.exe(name);
        // The new file takes the mode of the original. Windows will not rename a read-only file,
        // nor over one: there the attribute is lifted from the original for the renames and put
        // on the result (and the backup) afterwards.
        var read_only = false;
        if (ctx.cwd.statFile(ctx.io, orig, .{})) |st| {
            const mode = fsmode.modeAt(ctx.io, ctx.arena, ctx.cwd, orig, st);
            if (fsmode.is_windows) {
                if (mode & 0o200 == 0) {
                    read_only = true;
                    fsmode.setMode(ctx, orig, 0o666) catch {};
                }
            } else fsmode.setMode(ctx, e.ip_tmp, mode) catch {};
        } else |_| {}
        var backup: ?[]const u8 = null;
        if (e.cfg.suffix.len != 0) {
            const b = try backupName(ctx.arena, name, e.cfg.suffix);
            backup = b;
            ctx.cwd.rename(orig, ctx.cwd, b, ctx.io) catch |err| {
                if (read_only) fsmode.setMode(ctx, orig, 0o444) catch {};
                ctx.cwd.deleteFile(ctx.io, e.ip_tmp) catch {};
                return e.fatal(4, "cannot rename {s}: {s}", .{ name, applet.errText(err) });
            };
        }
        ctx.cwd.rename(e.ip_tmp, ctx.cwd, name, ctx.io) catch |err| {
            if (read_only) fsmode.setMode(ctx, backup orelse name, 0o444) catch {};
            ctx.cwd.deleteFile(ctx.io, e.ip_tmp) catch {};
            return e.fatal(4, "cannot rename {s}: {s}", .{ e.ip_tmp, applet.errText(err) });
        };
        if (read_only) {
            fsmode.setMode(ctx, name, 0o444) catch {};
            if (backup) |b| fsmode.setMode(ctx, b, 0o444) catch {};
        }
    }

    /// After a failure: the temporary file goes away, the original stays.
    fn abortInPlace(e: *Exec) void {
        const f = e.ip_file orelse return;
        e.ip_file = null;
        f.close(e.ctx.io);
        e.ctx.cwd.deleteFile(e.ctx.io, e.ip_tmp) catch {};
    }

    // ---- output files -----------------------------------------------------

    fn openOuts(e: *Exec) !void {
        const ctx = e.ctx;
        const outs = try ctx.arena.alloc(OutFile, e.prog.outs.len);
        e.outs = outs;
        for (e.prog.outs, outs) |name, *o| o.* = .{ .name = name, .sink = &e.wstdout_sink };
        for (e.prog.outs, outs) |name, *o| {
            if (mem.eql(u8, name, "/dev/stdout")) {
                o.sink = &e.wstdout_sink;
            } else if (mem.eql(u8, name, "/dev/stderr")) {
                o.sink = &e.stderr_sink;
            } else {
                const f = ctx.cwd.createFile(ctx.io, ctx.operand(name), .{}) catch |err|
                    return e.fatal(4, "couldn't open file {s}: {s}", .{ name, applet.errText(err) });
                o.file = f;
                const sink = try ctx.arena.create(Sink);
                const buf = try ctx.arena.alloc(u8, 4096);
                o.fw = f.writerStreaming(ctx.io, buf);
                sink.* = .{ .w = &o.fw.interface, .delim = e.cfg.delim };
                o.sink = sink;
            }
        }
    }

    fn closeOuts(e: *Exec) void {
        for (e.outs) |*o| if (o.file) |f| {
            o.sink.w.flush() catch {};
            f.close(e.ctx.io);
            o.file = null;
        };
    }

    // ---- the append queue -------------------------------------------------

    fn flushAppends(e: *Exec) !void {
        if (e.appends.items.len == 0) return;
        const ctx = e.ctx;
        const out = e.out;
        for (e.appends.items) |a| switch (a) {
            .text => |t| try out.raw(t),
            .file => |name| {
                try out.fix();
                if (mem.eql(u8, name, "/dev/stdin")) {
                    e.input.release();
                    _ = try ctx.in.streamRemaining(out.w);
                    continue;
                }
                const f = ctx.cwd.openFile(ctx.io, ctx.operand(name), .{}) catch continue;
                defer f.close(ctx.io);
                var buf: [8192]u8 = undefined;
                var r = f.readerStreaming(ctx.io, &buf);
                _ = r.interface.streamRemaining(out.w) catch |err| switch (err) {
                    error.ReadFailed => continue,
                    else => |x| return x,
                };
            },
        };
        e.appends.clearRetainingCapacity();
    }

    /// The next line of `R`'s file (as read, with its terminator), or null.
    fn nextRLine(e: *Exec, name: []const u8) !?[]const u8 {
        const ctx = e.ctx;
        var rf: ?*RFile = null;
        for (e.rfiles.items) |*r| if (mem.eql(u8, r.name, name)) {
            rf = r;
            break;
        };
        if (rf == null) {
            if (mem.eql(u8, name, "/dev/stdin")) e.input.release();
            const data: []const u8 = if (mem.eql(u8, name, "/dev/stdin"))
                try ctx.in.allocRemaining(ctx.arena, .unlimited)
            else
                ctx.cwd.readFileAlloc(ctx.io, ctx.operand(name), ctx.arena, .unlimited) catch "";
            try e.rfiles.append(ctx.arena, .{ .name = name, .data = data, .off = 0 });
            rf = &e.rfiles.items[e.rfiles.items.len - 1];
        }
        const r = rf.?;
        if (r.off >= r.data.len) return null;
        const rest = r.data[r.off..];
        const end = if (mem.indexOfScalar(u8, rest, e.cfg.delim)) |i| i + 1 else rest.len;
        r.off += end;
        return rest[0..end];
    }

    // ---- addresses --------------------------------------------------------

    fn regexFor(e: *Exec, r: ?*cmd.Re) !*cmd.Re {
        const re = r orelse e.last_re orelse return e.fatal(1, "no previous regular expression", .{});
        e.last_re = re;
        return re;
    }

    /// A search of `text` from `from`, in the scratch arena (which the
    /// caller has reset). A regex that sees NUL as the line break (-z with
    /// the M flag) searches a copy with 0 and 10 exchanged.
    fn find(e: *Exec, re: *cmd.Re, text: []const u8, from: usize) !?regex.Match {
        const a = e.scratch.allocator();
        if (!re.swap) return regex.search(&re.re, a, text, from, .{});
        const copy = try a.dupe(u8, text);
        for (copy) |*b| {
            if (b.* == 0) b.* = '\n' else if (b.* == '\n') b.* = 0;
        }
        return regex.search(&re.re, a, copy, from, .{});
    }

    fn reMatches(e: *Exec, r: ?*cmd.Re) !bool {
        const re = try e.regexFor(r);
        _ = e.scratch.reset(.retain_capacity);
        return (try e.find(re, e.psItems(), 0)) != null;
    }

    fn matchOne(e: *Exec, a: cmd.Addr) !bool {
        switch (a.kind) {
            .line => return e.line_no == a.n,
            .last => return e.isLast(),
            .re => return e.reMatches(a.re),
            .step => {
                if (a.step == 0) return e.line_no == a.n;
                return e.line_no >= a.n and (e.line_no - a.n) % a.step == 0;
            },
            .zero, .plus, .mult => return false,
        }
    }

    fn rawMatch(e: *Exec, c: *cmd.Cmd) !bool {
        const a1 = c.a1 orelse return true;
        const a2 = c.a2 orelse return e.matchOne(a1);
        if (c.active) {
            switch (a2.kind) {
                .line => {
                    if (e.line_no >= a2.n) c.active = false;
                    return e.line_no <= a2.n;
                },
                .plus, .mult => {
                    // unlike a line number, the end of `+N` and `~N` still
                    // matches a line past it (n and N may have skipped it)
                    if (e.line_no >= c.end_line) c.active = false;
                    return true;
                },
                .last => {
                    if (try e.isLast()) c.active = false;
                    return true;
                },
                .re, .step, .zero => {
                    if (try e.matchOne(a2)) c.active = false;
                    return true;
                },
            }
        }
        if (!try e.matchOne(a1)) return false;
        switch (a2.kind) {
            .line => if (a2.n <= e.line_no) return true,
            .plus => {
                if (a2.n == 0) return true;
                c.end_line = e.line_no + a2.n;
            },
            .mult => {
                if (a2.n == 0) return true;
                c.end_line = (e.line_no / a2.n + 1) * a2.n;
            },
            .last => if (try e.isLast()) return true,
            else => {},
        }
        c.active = true;
        return true;
    }

    fn matches(e: *Exec, c: *cmd.Cmd) !bool {
        return (try e.rawMatch(c)) != c.negate;
    }

    /// The text of `i` and `c`: its last newline is the line terminator
    /// (NUL with -z).
    fn emitText(e: *Exec, t: []const u8) !void {
        if (t.len == 0) return;
        try e.out.raw(t[0 .. t.len - 1]);
        try e.out.w.writeByte(e.cfg.delim);
    }

    // ---- the cycle ----------------------------------------------------------

    const Flow = enum { end, delete, restart, quit, quit_silent };

    fn autoprint(e: *Exec) !void {
        if (!e.cfg.quiet) try e.out.line(e.psItems(), e.ps_term);
    }

    fn cycle(e: *Exec) !void {
        while (true) {
            switch (try e.script()) {
                .end => {
                    try e.autoprint();
                    try e.flushAppends();
                    return;
                },
                .delete => {
                    try e.flushAppends();
                    return;
                },
                .restart => continue,
                .quit => {
                    try e.autoprint();
                    try e.flushAppends();
                    // after `q` the newline a short line owes is written
                    try e.out.fix();
                    return;
                },
                .quit_silent => return,
            }
        }
    }

    fn script(e: *Exec) !Flow {
        const cmds = e.prog.cmds;
        const delim = e.cfg.delim;
        var pc: usize = 0;
        while (pc < cmds.len) {
            const c = &cmds[pc];
            if (!try e.matches(c)) {
                pc = if (c.op == '{') c.target + 1 else pc + 1;
                continue;
            }
            switch (c.op) {
                '{', '}', ':', 'v' => {},
                '=' => {
                    var b: [24]u8 = undefined;
                    const s = std.fmt.bufPrint(&b, "{d}", .{e.line_no}) catch unreachable;
                    try e.out.raw(s);
                    try e.out.w.writeByte(delim);
                },
                'a' => try e.appends.append(e.ctx.arena, .{ .text = c.text }),
                'b' => {
                    pc = c.target;
                    continue;
                },
                'c' => {
                    if (!c.active) try e.emitText(c.text);
                    return .delete;
                },
                'd' => return .delete,
                'D' => {
                    const i = mem.indexOfScalar(u8, e.psItems(), delim) orelse return .delete;
                    e.ps_off += i + 1;
                    if (e.ps_off >= 65536 and e.ps_off * 2 >= e.ps.items.len) e.compact();
                    return .restart;
                },
                'F' => {
                    try e.out.raw(e.line_name);
                    try e.out.w.writeByte(delim);
                },
                'g' => {
                    e.ps.clearRetainingCapacity();
                    e.ps_off = 0;
                    try e.ps.appendSlice(e.ctx.arena, e.hs.items);
                    e.ps_term = e.hs_term;
                },
                'G' => {
                    try e.ps.append(e.ctx.arena, delim);
                    try e.ps.appendSlice(e.ctx.arena, e.hs.items);
                    e.ps_term = e.hs_term;
                },
                'h' => {
                    e.hs.clearRetainingCapacity();
                    try e.hs.appendSlice(e.ctx.arena, e.psItems());
                    e.hs_term = e.ps_term;
                },
                'H' => {
                    try e.hs.append(e.ctx.arena, delim);
                    try e.hs.appendSlice(e.ctx.arena, e.psItems());
                    e.hs_term = e.ps_term;
                },
                'i' => try e.emitText(c.text),
                'l' => try e.list(c.num orelse e.cfg.line_len),
                'n' => {
                    if (!try e.hasNext()) return .end;
                    try e.autoprint();
                    _ = try e.readLine(true);
                },
                'N' => {
                    if (!try e.hasNext()) return .end;
                    _ = try e.readLine(false);
                },
                'p' => try e.out.line(e.psItems(), e.ps_term),
                'P' => {
                    const ps = e.psItems();
                    if (mem.indexOfScalar(u8, ps, delim)) |i| {
                        try e.out.line(ps[0..i], true);
                    } else try e.out.line(ps, e.ps_term);
                },
                'q' => {
                    e.quit_code = @as(u8, @truncate(c.num orelse 0));
                    return .quit;
                },
                'Q' => {
                    e.quit_code = @as(u8, @truncate(c.num orelse 0));
                    return .quit_silent;
                },
                'r' => try e.appends.append(e.ctx.arena, .{ .file = c.text }),
                'R' => if (try e.nextRLine(c.text)) |l| try e.appends.append(e.ctx.arena, .{ .text = l }),
                's' => try e.substitute(c.sub.?),
                't' => if (e.replaced) {
                    e.replaced = false;
                    pc = c.target;
                    continue;
                },
                'T' => if (!e.replaced) {
                    pc = c.target;
                    continue;
                } else {
                    e.replaced = false;
                },
                'w' => try e.outs[c.out].sink.line(e.psItems(), e.ps_term),
                'W' => {
                    const sink = e.outs[c.out].sink;
                    const ps = e.psItems();
                    if (mem.indexOfScalar(u8, ps, delim)) |i| {
                        try sink.line(ps[0..i], true);
                    } else try sink.line(ps, e.ps_term);
                },
                'x' => {
                    e.compact();
                    mem.swap(std.ArrayList(u8), &e.ps, &e.hs);
                    mem.swap(bool, &e.ps_term, &e.hs_term);
                },
                'y' => {
                    const map = c.map.?;
                    for (e.psItems()) |*b| b.* = map[b.*];
                },
                'z' => {
                    e.ps.clearRetainingCapacity();
                    e.ps_off = 0;
                },
                else => unreachable,
            }
            pc += 1;
        }
        return .end;
    }

    // ---- l --------------------------------------------------------------------

    /// `l`: the pattern space with its unprintable bytes as escapes, lines
    /// of at most `width - 1` characters ended by a backslash, and a `$`.
    fn list(e: *Exec, width: u64) !void {
        const out = e.out;
        try out.fix();
        const w = out.w;
        var col: u64 = 0;
        var buf: [4]u8 = undefined;
        for (e.psItems()) |b| {
            const rep: []const u8 = switch (b) {
                '\\' => "\\\\",
                7 => "\\a",
                8 => "\\b",
                12 => "\\f",
                '\n' => "\\n",
                13 => "\\r",
                9 => "\\t",
                11 => "\\v",
                0x20...0x5b, 0x5d...0x7e => blk: {
                    buf[0] = b;
                    break :blk buf[0..1];
                },
                else => blk: {
                    buf = .{ '\\', '0' + (b >> 6), '0' + ((b >> 3) & 7), '0' + (b & 7) };
                    break :blk buf[0..4];
                },
            };
            if (width > 0 and col + rep.len > width - 1) {
                try w.writeByte('\\');
                try w.writeByte(e.cfg.delim);
                col = 0;
            }
            try w.writeAll(rep);
            col += rep.len;
        }
        try w.writeAll("$");
        try w.writeByte(e.cfg.delim);
    }

    // ---- s --------------------------------------------------------------------

    fn emit(e: *Exec, bytes: []const u8, mode: Case, once: *Case) !void {
        const arena = e.ctx.arena;
        if (bytes.len == 0) return;
        if (mode == .none and once.* == .none) return e.tmp.appendSlice(arena, bytes);
        for (bytes) |b0| {
            var b = b0;
            if (once.* != .none) {
                b = if (once.* == .upper) std.ascii.toUpper(b) else std.ascii.toLower(b);
                once.* = .none;
            } else switch (mode) {
                .upper => b = std.ascii.toUpper(b),
                .lower => b = std.ascii.toLower(b),
                .none => {},
            }
            try e.tmp.append(arena, b);
        }
    }

    fn replacement(e: *Exec, s: *const cmd.Subst, text: []const u8, m: regex.Match) !void {
        var mode: Case = .none;
        var once: Case = .none;
        for (s.parts) |p| switch (p) {
            .lit => |l| try e.emit(l, mode, &once),
            .group => |g| {
                if (g == 0) {
                    try e.emit(text[m.span.start..m.span.end], mode, &once);
                } else {
                    if (g > m.groups.len) return e.fatal(1, "invalid reference \\{d} on `s' command's RHS", .{g});
                    if (m.groups[g - 1]) |sp| try e.emit(text[sp.start..sp.end], mode, &once);
                }
            },
            .case => |c| switch (c) {
                .upper => {
                    mode = .upper;
                    once = .none;
                },
                .lower => {
                    mode = .lower;
                    once = .none;
                },
                .upper_one => once = .upper,
                .lower_one => once = .lower,
                .end => {
                    mode = .none;
                    once = .none;
                },
            },
        };
    }

    fn substitute(e: *Exec, s: *const cmd.Subst) !void {
        const re = try e.regexFor(s.re);
        const arena = e.ctx.arena;
        const text = e.psItems();
        e.tmp.clearRetainingCapacity();
        var count: usize = 0;
        var copied: usize = 0;
        var pos: usize = 0;
        var prev_end: ?usize = null;
        var done = false;
        while (pos <= text.len) {
            _ = e.scratch.reset(.retain_capacity);
            const m = (try e.find(re, text, pos)) orelse break;
            const start = m.span.start;
            const end = m.span.end;
            if (start == end and prev_end != null and prev_end.? == start) {
                // an empty match right after a match is not a match
                if (start >= text.len) break;
                pos = start + 1;
                continue;
            }
            count += 1;
            prev_end = end;
            if (count >= s.nth) {
                try e.tmp.appendSlice(arena, text[copied..start]);
                try e.replacement(s, text, m);
                copied = end;
                done = true;
                if (!s.global) break;
            }
            if (end == start) {
                if (start >= text.len) break;
                pos = end + 1;
            } else pos = end;
        }
        if (!done) return;
        try e.tmp.appendSlice(arena, text[copied..]);
        mem.swap(std.ArrayList(u8), &e.ps, &e.tmp);
        e.ps_off = 0;
        e.replaced = true;
        if (s.print) try e.out.line(e.ps.items, e.ps_term);
        if (s.out) |o| try e.outs[o].sink.line(e.ps.items, e.ps_term);
    }
};

/// The name `-i` gives the original: `*` in the suffix stands for the
/// file's own name, without `*` the suffix is added; a suffix with a
/// directory part names the place; else the backup is beside the file.
pub fn backupName(arena: Allocator, name: []const u8, suffix: []const u8) ![]const u8 {
    const base = std.fs.path.basename(name);
    var b: std.ArrayList(u8) = .empty;
    if (mem.indexOfScalar(u8, suffix, '*') != null) {
        for (suffix) |c| {
            if (c == '*') try b.appendSlice(arena, base) else try b.append(arena, c);
        }
    } else {
        try b.appendSlice(arena, base);
        try b.appendSlice(arena, suffix);
    }
    if (mem.indexOfAny(u8, b.items, "/\\") != null) return b.items;
    if (std.fs.path.dirname(name)) |d| return fsmode.joinPath(arena, d, b.items);
    return b.items;
}

const testing = std.testing;

fn runScript(script: []const u8, input: []const u8, cfg_in: Config) ![]const u8 {
    const sed_parse = @import("sed_parse.zig");
    const arena = testing.allocator;
    var arena_state: std.heap.ArenaAllocator = .init(arena);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    const chunks = [_]sed_parse.Chunk{.{ .start = 0, .len = script.len }};
    var p = sed_parse.Parser.init(a, script, &chunks, .{});
    const prog = try p.parse();
    var env: std.process.Environ.Map = .init(a);
    var in: Io.Reader = .fixed(input);
    var out: Io.Writer.Allocating = .init(a);
    var err: Io.Writer.Allocating = .init(a);
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var ctx: applet.Ctx = .{ .io = testing.io, .arena = a, .env = &env, .name = "sed", .in = &in, .out = &out.writer, .err = &err.writer, .cwd = tmp.dir };
    var cfg = cfg_in;
    cfg.files = &.{"-"};
    const e = try Exec.init(&ctx, prog, cfg);
    _ = try e.run();
    return testing.allocator.dupe(u8, out.written());
}

fn expectRun(script: []const u8, input: []const u8, want: []const u8) !void {
    const got = try runScript(script, input, .{});
    defer testing.allocator.free(got);
    try testing.expectEqualStrings(want, got);
}

test "s: global, nth, empty matches, case conversion" {
    try expectRun("s/b*/X/g", "abc\n", "XaXcX\n");
    try expectRun("s/a/b/2g", "aaa\n", "abb\n");
    try expectRun("s/\\(.*\\) \\(.*\\)/\\U\\1\\E \\u\\2/", "hello world\n", "HELLO World\n");
    try expectRun("s/x*/-/2", "abc\n", "a-bc\n");
}

test "the missing last newline stays missing" {
    try expectRun("p", "a", "a\na");
    try expectRun("$!N;P;D", "a\nb", "a\nb");
    try expectRun("x", "a", "\n");
    try expectRun("G", "a", "a\n\n");
}

test "N and n at the end, ranges, c" {
    try expectRun("N", "a\nb\nc\n", "a\nb\nc\n");
    try expectRun("n;d", "a\nb\nc\n", "a\nc\n");
    try expectRun("2,3c\\X", "1\n2\n3\n4\n", "1\nX\n4\n");
    try expectRun("2,4{p;n;n}", "1\n2\n3\n4\n5\n6\n", "1\n2\n2\n3\n4\n5\n6\n");
    try expectRun("0,/a/s/a/X/", "a\na\n", "X\na\n");
    try expectRun("4,~4d", "1\n2\n3\n4\n5\n6\n7\n8\n9\n", "1\n2\n3\n9\n");
}

test "labels, hold space, a i r order" {
    try expectRun(":a;N;$!ba;s/\\n/ /g", "1\n2\n3\n", "1 2 3\n");
    try expectRun("1!G;h;$!d", "a\nb\nc\n", "c\nb\na\n");
    try expectRun("a A\ni I", "x\n", "I\nx\nA\n");
}

test "l wraps at width - 1 and escapes" {
    const got = try runScript("l 5", "abc\tdef\n", .{ .quiet = true });
    defer testing.allocator.free(got);
    try testing.expectEqualStrings("abc\\\n\\tde\\\nf$\n", got);
    const got2 = try runScript("l 1", "ab\n", .{ .quiet = true });
    defer testing.allocator.free(got2);
    try testing.expectEqualStrings("\\\na\\\nb$\n", got2);
}

test "backupName" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    try testing.expectEqualStrings("f.bak", try backupName(a, "f", ".bak"));
    try testing.expectEqualStrings("d/bk_f", try backupName(a, "d/f", "bk_*"));
    try testing.expectEqualStrings("old/f", try backupName(a, "d/f", "old/*"));
}
