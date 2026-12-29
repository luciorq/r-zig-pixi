//! fscopy: copying files, symbolic links and trees, the engine of cp, of
//! mv when a rename cannot cross file systems, and (copyData) of install.
//! std only.
//!
//! A `Copier` copies `src` to exactly `dst` (the caller has already
//! worked out that `dst` is the final path, not a directory to copy
//! into). Every error is reported on `ctx.err` as the tool's message and
//! sets `status` to 1; the copy goes on with the next file, as cp does.
//!
//! What it does, as cp does it:
//!   * a regular file: the data is written into `dst`. A new file gets the
//!     source's permission bits (rwx, no set-id bits) less the umask; an
//!     existing one keeps its own mode and inode (written through, also
//!     through a symbolic link, but not through a dangling one). When it
//!     cannot be opened for writing and `force` is set it is removed and
//!     made again.
//!   * a directory (needs `recursive`): created, its entries copied in
//!     name order, then given the source's mode less the umask (with
//!     `preserve_mode` exactly the source's). It is made writable while
//!     it is filled, so a read-only directory can be copied. A destination
//!     inside the source (`cp -r . backup`) is made and the rest copied; when
//!     the copy meets the destination it says so (an error, as cp does), and
//!     a symbolic link cycle is an error too.
//!   * a symbolic link, when not followed: made again with the same text;
//!     an existing destination (not a directory) is replaced.
//!   * other kinds (fifo, device, socket): read like a file when `recursive`
//!     is not set; otherwise an error, "cannot copy special file" (std has
//!     no mkfifo or mknod).
//!   * `deref` says which symbolic links are followed: `always` all,
//!     `cmdline` those of the command line (level 0), `never` none.
//!   * `preserve_times`: access and modification times; `preserve_mode`:
//!     the exact mode including set-id and sticky bits; `preserve_links`:
//!     files that were hard links of one another in the source are hard
//!     links in the copy. Ownership is never preserved (std's Stat does
//!     not carry it). On Windows modes are the read-only attribute and a
//!     directory's times are not set.
//!   * `no_clobber` leaves an existing destination alone (no error);
//!     `update` does so when the destination is not older than the source.
const std = @import("std");
const Io = std.Io;
const applet = @import("applet.zig");
const fsmode = @import("fsmode.zig");

pub const Deref = enum { never, cmdline, always };

pub const Options = struct {
    recursive: bool = false,
    deref: Deref = .always,
    preserve_mode: bool = false,
    preserve_times: bool = false,
    preserve_links: bool = false,
    force: bool = false,
    no_clobber: bool = false,
    update: bool = false,
    verbose: bool = false,
};

pub const Copier = struct {
    ctx: *applet.Ctx,
    o: Options,
    status: u8 = 0,
    umask: u32,
    /// inode of a source file with more than one link -> the first copy's path
    links: std.AutoHashMapUnmanaged(Io.File.INode, []const u8) = .empty,
    /// inodes of the directories being copied (for a cycle)
    ancestors: std.ArrayList(Io.File.INode) = .empty,
    /// the inode of the destination directory when it is inside the source
    /// (`cp -r . backup`): the copy goes on with the rest and says so when
    /// it meets that directory, as cp does
    skip_inode: ?Io.File.INode = null,
    skip_src: []const u8 = "",
    skip_dst: []const u8 = "",
    /// The operand as given, for the `-v` line, when it was found by the
    /// `.exe` rule (`prog` for `prog.exe`); null otherwise.
    label: ?[]const u8 = null,

    pub fn init(ctx: *applet.Ctx, o: Options) Copier {
        return .{ .ctx = ctx, .o = o, .umask = fsmode.umask() };
    }

    fn bad(c: *Copier, comptime fmt: []const u8, args: anytype) void {
        c.ctx.warn(fmt, args);
        c.status = 1;
    }

    fn lstat(c: *Copier, path: []const u8) ?Io.File.Stat {
        return c.ctx.cwd.statFile(c.ctx.io, path, .{ .follow_symlinks = false }) catch null;
    }

    /// Copies `src` to `dst` (the final path). `level` 0 is a command-line
    /// operand. Never fails on a file's account: see `status`.
    pub fn copy(c: *Copier, src_given: []const u8, dst_given: []const u8, level: usize) void {
        var src = src_given;
        var dst = dst_given;
        if (level == 0) {
            c.label = null;
            if (fsmode.is_windows) {
                // MSYS2's rule (fsmode.exeFile): `cp prog x` copies `prog.exe` when that is all
                // there is, and the copy is a program too: `x.exe`. A destination that is not
                // there while `<dst>.exe` is, is the `.exe` file.
                const f = fsmode.exeFile(c.ctx.io, c.ctx.arena, c.ctx.cwd, src);
                if (f.added) {
                    src = f.path;
                    c.label = src_given;
                    if (!fsmode.hasExe(dst) and !(dst.len > 0 and std.fs.path.isSep(dst[dst.len - 1]))) dst = fsmode.withExe(c.ctx.arena, dst) catch dst;
                }
                if (!c.o.recursive or f.added) dst = fsmode.exePath(c.ctx.io, c.ctx.arena, c.ctx.cwd, dst);
            }
        }
        const follow = switch (c.o.deref) {
            .always => true,
            .cmdline => level == 0,
            .never => false,
        };
        if (fsmode.is_windows and std.mem.eql(u8, src, "/dev/null") and !c.o.recursive) {
            // Windows has no /dev/null: it reads as an empty file, as the character device does
            if (c.lstat(dst)) |d| {
                if (d.kind == .directory) return c.bad("cannot overwrite directory '{s}' with non-directory", .{dst});
                if (c.o.no_clobber) return;
            }
            const out = c.createDest(dst, 0o666) orelse return;
            out.close(c.ctx.io);
            c.say(src, dst);
            return;
        }
        const st = c.ctx.cwd.statFile(c.ctx.io, src, .{ .follow_symlinks = follow }) catch |e| {
            c.bad("cannot stat '{s}': {s}", .{ src, applet.errText(e) });
            return;
        };
        switch (st.kind) {
            .directory => {
                if (!c.o.recursive) {
                    c.bad("-r not specified; omitting directory '{s}'", .{src});
                    return;
                }
                c.copyDir(src, dst, st, level);
            },
            .file => c.copyFile(src, dst, st),
            .sym_link => c.copySymlink(src, dst),
            // without recursion a device, fifo or socket is read like a file
            // (`cp /dev/null f`); a recursive copy would have to make the
            // node itself, and std has no mknod
            .character_device, .block_device, .named_pipe, .unix_domain_socket => if (c.o.recursive)
                c.bad("cannot copy special file '{s}'", .{src})
            else
                c.copyFile(src, dst, st),
            else => c.bad("cannot copy special file '{s}'", .{src}),
        }
    }

    fn sameFile(a: Io.File.Stat, b: Io.File.Stat) bool {
        return a.inode == b.inode and a.kind == b.kind and a.size == b.size and a.mtime.nanoseconds == b.mtime.nanoseconds;
    }

    fn say(c: *Copier, src: []const u8, dst: []const u8) void {
        if (c.o.verbose) c.ctx.out.print("'{s}' -> '{s}'\n", .{ c.label orelse src, dst }) catch {};
    }

    fn copyFile(c: *Copier, src: []const u8, dst: []const u8, st: Io.File.Stat) void {
        const ctx = c.ctx;
        if (c.lstat(dst)) |d0| {
            var d = d0;
            if (d0.kind == .sym_link) {
                d = ctx.cwd.statFile(ctx.io, dst, .{}) catch {
                    c.bad("not writing through dangling symlink '{s}'", .{dst});
                    return;
                };
            }
            if (d.kind == .directory) {
                c.bad("cannot overwrite directory '{s}' with non-directory", .{dst});
                return;
            }
            if (sameFile(st, d)) {
                c.bad("'{s}' and '{s}' are the same file", .{ src, dst });
                return;
            }
            if (c.o.no_clobber) return;
            if (c.o.update and st.mtime.nanoseconds <= d.mtime.nanoseconds) return;
        }
        if (c.o.preserve_links and st.nlink > 1) {
            if (c.links.get(st.inode)) |first| {
                if (c.linkTo(first, dst)) {
                    c.say(src, dst);
                    return;
                }
            }
        }
        const in = ctx.cwd.openFile(ctx.io, src, .{}) catch |e| {
            c.bad("cannot open '{s}' for reading: {s}", .{ src, applet.errText(e) });
            return;
        };
        defer in.close(ctx.io);
        const mode = fsmode.modeAt(ctx.io, ctx.arena, ctx.cwd, src, st);
        const dst_existed = c.lstat(dst) != null;
        const out = c.createDest(dst, mode & 0o777) orelse return;
        var failed = false;
        copyData(ctx.io, in, out) catch |e| {
            c.bad("error copying '{s}' to '{s}': {s}", .{ src, dst, applet.errText(e) });
            failed = true;
        };
        out.close(ctx.io);
        if (failed) return;
        // std's Windows createFile does not apply the mode: a new copy of a read-only file is made read-only now
        if (fsmode.is_windows and !dst_existed and mode & 0o200 == 0) fsmode.setMode(ctx, dst, mode) catch {};
        c.finishNode(src, dst, st, false);
        c.say(src, dst);
        if (c.o.preserve_links and st.nlink > 1) {
            const keep = ctx.arena.dupe(u8, dst) catch return;
            c.links.put(ctx.arena, st.inode, keep) catch {};
        }
    }

    /// The destination file opened for writing, truncated, made when it is
    /// not there; with `force` an existing one that cannot be opened is
    /// removed first.
    fn createDest(c: *Copier, dst: []const u8, mode: u32) ?Io.File {
        const ctx = c.ctx;
        const first = ctx.cwd.createFile(ctx.io, dst, .{ .permissions = fsmode.perms(mode) });
        if (first) |f| return f else |e| {
            const retry = c.o.force and (e == error.AccessDenied or e == error.PermissionDenied);
            if (retry) {
                if (ctx.cwd.deleteFile(ctx.io, dst)) |_| {
                    if (ctx.cwd.createFile(ctx.io, dst, .{ .permissions = fsmode.perms(mode) })) |f| return f else |e2| {
                        c.bad("cannot create regular file '{s}': {s}", .{ dst, applet.errText(e2) });
                        return null;
                    }
                } else |_| {}
            }
            c.bad("cannot create regular file '{s}': {s}", .{ dst, applet.errText(e) });
            return null;
        }
    }

    /// Mode and times of a finished copy (`dst` exists, closed).
    fn finishNode(c: *Copier, src: []const u8, dst: []const u8, st: Io.File.Stat, is_dir: bool) void {
        const ctx = c.ctx;
        if (c.o.preserve_times) {
            const at: Io.File.SetTimestamp = .init(st.atime);
            fsmode.setTimes(ctx, dst, at, .{ .new = st.mtime }, true) catch |e| {
                if (!(is_dir and e == error.IsDir)) c.bad("cannot preserve times of '{s}': {s}", .{ dst, applet.errText(e) });
            };
        }
        if (c.o.preserve_mode) {
            fsmode.setMode(ctx, dst, fsmode.modeAt(ctx.io, ctx.arena, ctx.cwd, src, st)) catch |e| c.bad("cannot preserve permissions of '{s}': {s}", .{ dst, applet.errText(e) });
        }
    }

    /// `dst` made a hard link of `first`; false when that cannot be done
    /// (the file is then copied instead).
    fn linkTo(c: *Copier, first: []const u8, dst: []const u8) bool {
        const ctx = c.ctx;
        if (c.lstat(dst) != null) ctx.cwd.deleteFile(ctx.io, dst) catch return false;
        fsmode.hardLink(ctx, first, dst, false) catch return false;
        return true;
    }

    fn copySymlink(c: *Copier, src: []const u8, dst: []const u8) void {
        const ctx = c.ctx;
        var buf: [8192]u8 = undefined;
        const n = ctx.cwd.readLink(ctx.io, src, &buf) catch |e| {
            c.bad("cannot read symbolic link '{s}': {s}", .{ src, applet.errText(e) });
            return;
        };
        const target = buf[0..n];
        if (c.lstat(dst)) |d| {
            if (d.kind == .directory) {
                c.bad("cannot overwrite directory '{s}' with non-directory", .{dst});
                return;
            }
            if (c.o.no_clobber) return;
            ctx.cwd.deleteFile(ctx.io, dst) catch |e| {
                c.bad("cannot remove '{s}': {s}", .{ dst, applet.errText(e) });
                return;
            };
        }
        const is_dir = if (ctx.cwd.statFile(ctx.io, src, .{})) |s| s.kind == .directory else |_| false;
        ctx.cwd.symLink(ctx.io, target, dst, .{ .is_directory = is_dir }) catch |e| {
            c.bad("cannot create symbolic link '{s}': {s}", .{ dst, applet.errText(e) });
            return;
        };
        c.say(src, dst);
    }

    fn real(c: *Copier, path: []const u8) ?[]const u8 {
        const p = c.ctx.cwd.realPathFileAlloc(c.ctx.io, path, c.ctx.arena) catch return null;
        return p;
    }

    /// Whether `dst` (which need not exist) is `src` or below it.
    pub fn isInside(c: *Copier, src: []const u8, dst: []const u8) bool {
        const s = c.real(src) orelse return false;
        var d: []const u8 = undefined;
        if (c.real(dst)) |p| {
            d = p;
        } else {
            const parent = std.fs.path.dirname(dst) orelse ".";
            const pd = c.real(parent) orelse return false;
            d = std.fs.path.join(c.ctx.arena, &.{ pd, std.fs.path.basename(dst) }) catch return false;
        }
        const sl = std.mem.trimEnd(u8, s, "/\\");
        if (d.len == sl.len) return std.mem.eql(u8, d, sl);
        return d.len > sl.len and std.mem.startsWith(u8, d, sl) and std.fs.path.isSep(d[sl.len]);
    }

    fn copyDir(c: *Copier, src: []const u8, dst: []const u8, st: Io.File.Stat, level: usize) void {
        const ctx = c.ctx;
        const inside = level == 0 and c.isInside(src, dst);
        if (inside) if (c.lstat(dst)) |there| if (there.inode == st.inode) {
            c.bad("'{s}' and '{s}' are the same file", .{ src, dst });
            return;
        };
        for (c.ancestors.items) |a| if (a == st.inode) {
            c.bad("cannot copy cyclic symbolic link '{s}'", .{src});
            return;
        };
        var created = false;
        if (c.lstat(dst)) |d| {
            if (d.kind != .directory) {
                // a symbolic link to a directory is as good as the directory
                const through = if (d.kind == .sym_link) (ctx.cwd.statFile(ctx.io, dst, .{}) catch null) else null;
                if (through == null or through.?.kind != .directory) {
                    c.bad("cannot overwrite non-directory '{s}' with directory '{s}'", .{ dst, src });
                    return;
                }
            }
        } else {
            ctx.cwd.createDir(ctx.io, dst, fsmode.perms((fsmode.modeAt(ctx.io, ctx.arena, ctx.cwd, src, st) & 0o777) | 0o700)) catch |e| {
                c.bad("cannot create directory '{s}': {s}", .{ dst, applet.errText(e) });
                return;
            };
            created = true;
            c.say(src, dst);
        }
        if (inside) {
            if (c.lstat(dst)) |made| {
                c.skip_inode = made.inode;
                c.skip_src = src;
                c.skip_dst = dst;
            }
        }
        // the names first, so that the directory is not held open while the
        // tree below is copied
        var names: std.ArrayList([]const u8) = .empty;
        {
            var dir = ctx.cwd.openDir(ctx.io, src, .{ .iterate = true }) catch |e| {
                c.bad("cannot open directory '{s}': {s}", .{ src, applet.errText(e) });
                // the new directory still gets the source's mode, as cp leaves it
                if (created) fsmode.setMode(ctx, dst, fsmode.modeAt(ctx.io, ctx.arena, ctx.cwd, src, st) & 0o777 & ~c.umask) catch {};
                return;
            };
            defer dir.close(ctx.io);
            var it = dir.iterate();
            while (true) {
                const entry = (it.next(ctx.io) catch |e| {
                    c.bad("cannot read directory '{s}': {s}", .{ src, applet.errText(e) });
                    break;
                }) orelse break;
                names.append(ctx.arena, ctx.arena.dupe(u8, entry.name) catch return) catch return;
            }
        }
        std.mem.sort([]const u8, names.items, {}, lessName);
        c.ancestors.append(ctx.arena, st.inode) catch return;
        for (names.items) |name| {
            const s = fsmode.joinPath(ctx.arena, src, name) catch return;
            const d = fsmode.joinPath(ctx.arena, dst, name) catch return;
            if (c.skip_inode) |skip| {
                const child = c.lstat(s);
                if (child != null and child.?.kind == .directory and child.?.inode == skip) {
                    c.bad("cannot copy a directory, '{s}', into itself, '{s}'", .{ c.skip_src, c.skip_dst });
                    continue;
                }
            }
            c.copy(s, d, level + 1);
        }
        _ = c.ancestors.pop();
        if (created or c.o.preserve_mode) {
            const final = if (c.o.preserve_mode) fsmode.modeAt(ctx.io, ctx.arena, ctx.cwd, src, st) else fsmode.modeAt(ctx.io, ctx.arena, ctx.cwd, src, st) & 0o777 & ~c.umask;
            fsmode.setMode(ctx, dst, final) catch |e| c.bad("cannot set permissions of '{s}': {s}", .{ dst, applet.errText(e) });
        }
        if (c.o.preserve_times) c.finishNode(src, dst, st, true);
    }
};

fn lessName(_: void, a: []const u8, b: []const u8) bool {
    return std.mem.lessThan(u8, a, b);
}

/// All of `in`'s bytes into `out` (both open, at their starts).
pub fn copyData(io: Io, in: Io.File, out: Io.File) !void {
    var buf: [65536]u8 = undefined;
    while (true) {
        const n = in.readStreaming(io, &.{&buf}) catch |e| switch (e) {
            error.EndOfStream => return,
            else => |other| return other,
        };
        try out.writeStreamingAll(io, buf[0..n]);
    }
}

// ---------------------------------------------------------------------
// tests

const testing = std.testing;
const builtin = @import("builtin");

fn testCtx(arena: std.mem.Allocator, dir: Io.Dir, out: *Io.Writer.Allocating, err: *Io.Writer.Allocating) !applet.Ctx {
    const env = try arena.create(std.process.Environ.Map);
    env.* = .init(arena);
    const in = try arena.create(Io.Reader);
    in.* = .fixed("");
    return .{ .io = testing.io, .arena = arena, .env = env, .name = "cp", .in = in, .out = &out.writer, .err = &err.writer, .cwd = dir };
}

test "a tree: files, modes less the umask, a read-only directory, symlinks, hard links" {
    if (builtin.os.tag == .windows) return error.SkipZigTest;
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const io = testing.io;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.createDirPath(io, "src/sub");
    try tmp.dir.writeFile(io, .{ .sub_path = "src/a", .data = "alpha" });
    try tmp.dir.writeFile(io, .{ .sub_path = "src/sub/b", .data = "beta" });
    try fsmode.setPermsAt(io, tmp.dir, "src/a", 0o751);
    try fsmode.setPermsAt(io, tmp.dir, "src/sub/b", 0o444);
    try tmp.dir.symLink(io, "a", "src/ln", .{});
    try tmp.dir.hardLink("src/a", tmp.dir, "src/hl", io, .{});
    try fsmode.setPermsAt(io, tmp.dir, "src/sub", 0o555);
    defer fsmode.setPermsAt(io, tmp.dir, "src/sub", 0o755) catch {};
    defer fsmode.setPermsAt(io, tmp.dir, "dst/sub", 0o755) catch {};
    defer fsmode.setPermsAt(io, tmp.dir, "dst2/sub", 0o755) catch {};

    var out: Io.Writer.Allocating = .init(arena);
    var err: Io.Writer.Allocating = .init(arena);
    var ctx = try testCtx(arena, tmp.dir, &out, &err);
    const mask = fsmode.umask();
    var c: Copier = .init(&ctx, .{ .recursive = true, .deref = .never, .verbose = true });
    c.copy("src", "dst", 0);
    try testing.expectEqual(@as(u8, 0), c.status);
    try testing.expectEqualStrings("alpha", try tmp.dir.readFileAlloc(io, "dst/a", arena, .unlimited));
    try testing.expectEqualStrings("beta", try tmp.dir.readFileAlloc(io, "dst/sub/b", arena, .unlimited));
    try testing.expectEqual(@as(u32, 0o751 & ~mask), try fstest.modeAt(tmp.dir, "dst/a"));
    try testing.expectEqual(@as(u32, 0o444 & ~mask), try fstest.modeAt(tmp.dir, "dst/sub/b"));
    try testing.expectEqual(@as(u32, 0o555 & ~mask), try fstest.modeAt(tmp.dir, "dst/sub"));
    var buf: [32]u8 = undefined;
    const n = try tmp.dir.readLink(io, "dst/ln", &buf);
    try testing.expectEqualStrings("a", buf[0..n]);
    // not hard links without preserve_links
    try testing.expectEqual(@as(Io.File.NLink, 1), (try tmp.dir.statFile(io, "dst/hl", .{})).nlink);
    try testing.expect(std.mem.indexOf(u8, out.written(), "'src/a' -> 'dst/a'\n") != null);

    // -a: exact modes, times, hard links
    try tmp.dir.setTimestamps(io, "src/a", .{ .access_timestamp = .{ .new = .{ .nanoseconds = 5_000_000_000 } }, .modify_timestamp = .{ .new = .{ .nanoseconds = 7_000_000_000 } } });
    var c2: Copier = .init(&ctx, .{ .recursive = true, .deref = .never, .preserve_mode = true, .preserve_times = true, .preserve_links = true });
    c2.copy("src", "dst2", 0);
    try testing.expectEqual(@as(u8, 0), c2.status);
    try testing.expectEqual(@as(u32, 0o751), try fstest.modeAt(tmp.dir, "dst2/a"));
    try testing.expectEqual(@as(u32, 0o555), try fstest.modeAt(tmp.dir, "dst2/sub"));
    const st = try tmp.dir.statFile(io, "dst2/a", .{});
    try testing.expectEqual(@as(i96, 7_000_000_000), st.mtime.nanoseconds);
    try testing.expectEqual(@as(Io.File.NLink, 2), st.nlink);
}

test "errors: into itself, a directory without recursive, special target, same file, dangling" {
    if (builtin.os.tag == .windows) return error.SkipZigTest;
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const io = testing.io;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.createDirPath(io, "d/e");
    try tmp.dir.writeFile(io, .{ .sub_path = "f", .data = "x" });
    try tmp.dir.symLink(io, "nowhere", "dang", .{});
    var out: Io.Writer.Allocating = .init(arena);
    var err: Io.Writer.Allocating = .init(arena);
    var ctx = try testCtx(arena, tmp.dir, &out, &err);
    var c: Copier = .init(&ctx, .{ .recursive = true, .deref = .never });
    try tmp.dir.writeFile(io, .{ .sub_path = "d/top", .data = "top" });
    c.copy("d", "d/new", 0);
    // the rest is copied, the copy of itself is refused with a message and status 1
    try testing.expectEqual(@as(u8, 1), c.status);
    try testing.expect(std.mem.indexOf(u8, err.written(), "into itself") != null);
    try testing.expectEqualStrings("top", try tmp.dir.readFileAlloc(io, "d/new/top", arena, .unlimited));
    _ = try tmp.dir.statFile(io, "d/new/e", .{});
    try testing.expectError(error.FileNotFound, tmp.dir.statFile(io, "d/new/new", .{}));
    var c2: Copier = .init(&ctx, .{});
    c2.copy("d", "d2", 0);
    try testing.expectEqual(@as(u8, 1), c2.status);
    var c3: Copier = .init(&ctx, .{});
    c3.copy("f", "f", 0);
    try testing.expectEqual(@as(u8, 1), c3.status);
    var c4: Copier = .init(&ctx, .{});
    c4.copy("f", "dang", 0);
    try testing.expectEqual(@as(u8, 1), c4.status);
    try testing.expectError(error.FileNotFound, tmp.dir.statFile(io, "nowhere", .{}));
    // a symlink cycle followed
    try tmp.dir.symLink(io, "..", "d/e/up", .{});
    var c5: Copier = .init(&ctx, .{ .recursive = true, .deref = .always });
    c5.copy("d", "d3", 0);
    try testing.expectEqual(@as(u8, 1), c5.status);
}

test "no_clobber, update, force, a symlink replaced" {
    if (builtin.os.tag == .windows) return error.SkipZigTest;
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const io = testing.io;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(io, .{ .sub_path = "new", .data = "N" });
    try tmp.dir.writeFile(io, .{ .sub_path = "old", .data = "O" });
    try tmp.dir.setTimestamps(io, "new", .{ .modify_timestamp = .{ .new = .{ .nanoseconds = 2_000_000_000 } } });
    try tmp.dir.setTimestamps(io, "old", .{ .modify_timestamp = .{ .new = .{ .nanoseconds = 1_000_000_000 } } });
    var out: Io.Writer.Allocating = .init(arena);
    var err: Io.Writer.Allocating = .init(arena);
    var ctx = try testCtx(arena, tmp.dir, &out, &err);
    var a: Copier = .init(&ctx, .{ .no_clobber = true });
    a.copy("new", "old", 0);
    try testing.expectEqualStrings("O", try tmp.dir.readFileAlloc(io, "old", arena, .unlimited));
    var up1: Copier = .init(&ctx, .{ .update = true });
    up1.copy("old", "new", 0);
    try testing.expectEqualStrings("N", try tmp.dir.readFileAlloc(io, "new", arena, .unlimited));
    var up2: Copier = .init(&ctx, .{ .update = true });
    up2.copy("new", "old", 0);
    try testing.expectEqualStrings("N", try tmp.dir.readFileAlloc(io, "old", arena, .unlimited));
    // a read-only destination: refused, then with force replaced
    try tmp.dir.writeFile(io, .{ .sub_path = "ro", .data = "R" });
    try fsmode.setPermsAt(io, tmp.dir, "ro", 0o444);
    var f0: Copier = .init(&ctx, .{});
    f0.copy("new", "ro", 0);
    // (running as root the write succeeds; nothing to check then)
    if (f0.status == 1) {
        var f1: Copier = .init(&ctx, .{ .force = true });
        f1.copy("new", "ro", 0);
        try testing.expectEqual(@as(u8, 0), f1.status);
        try testing.expectEqualStrings("N", try tmp.dir.readFileAlloc(io, "ro", arena, .unlimited));
    }
    // a symlink copy replaces what is there
    try tmp.dir.symLink(io, "new", "sl", .{});
    var s1: Copier = .init(&ctx, .{ .deref = .never });
    s1.copy("sl", "old", 0);
    var buf: [16]u8 = undefined;
    const n = try tmp.dir.readLink(io, "old", &buf);
    try testing.expectEqualStrings("new", buf[0..n]);
}

const fstest = @import("fstest.zig");
