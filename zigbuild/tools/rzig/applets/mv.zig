//! mv: rename files and directories (POSIX.1-2024 mv). `mv SRC DST`,
//! `mv SRC... DIR`, `mv -t DIR SRC...`, `mv -T SRC DST`.
//!
//! A rename is tried first. When it cannot cross file systems the source
//! is copied (fscopy.zig: a tree, links kept as links, mode, times and
//! hard links kept) and then removed (fsremove.zig); a failure of the
//! copy leaves the source and may leave a partial copy, as mv does.
//!
//! Options: -f (accepted: nothing is ever asked), -i (accepted, never
//! asks: there is no terminal), -n (do not overwrite), -u (only when the
//! source is newer), -v (prints `renamed 'a' -> 'b'`), -t DIR, -T; long
//! forms --force --interactive --no-clobber --update --verbose
//! --target-directory=DIR --no-target-directory. Any other option (-b, -S,
//! -Z, ...) is exit status 2. An existing destination is replaced; a
//! directory is not replaced by a file nor a file by a directory; a
//! directory cannot be moved into itself. Windows: a rename over an existing
//! file replaces it; modes are the read-only attribute.
//!
//! Windows, MSYS2's `.exe` rule (fsmode.exeFile, one function for every applet): a source `prog` that
//!   names nothing is `prog.exe`; into a directory it keeps the file's own name (`mv prog d` makes
//!   `d/prog.exe`); to another name a real program (a file the system loads) gets `.exe` (`mv prog x`
//!   makes `x.exe`), a file that only has the name does not; `mv prog.exe prog` takes the `.exe` off.
//!   Linux and macOS: `prog` is never `prog.exe`.
const std = @import("std");
const applet = @import("applet.zig");
const opts = @import("opts.zig");
const fscopy = @import("fscopy.zig");
const fsremove = @import("fsremove.zig");

const longs = [_]opts.Long{
    .{ .name = "force", .short = 'f' },
    .{ .name = "interactive", .short = 'i' },
    .{ .name = "no-clobber", .short = 'n' },
    .{ .name = "update", .short = 'u' },
    .{ .name = "verbose", .short = 'v' },
    .{ .name = "target-directory", .arg = true, .short = 't' },
    .{ .name = "no-target-directory", .short = 'T' },
};

const Mover = struct {
    ctx: *applet.Ctx,
    no_clobber: bool,
    update: bool,
    verbose: bool,
    status: u8 = 0,
    copier: fscopy.Copier,

    fn bad(m: *Mover, comptime fmt: []const u8, args: anytype) void {
        m.ctx.warn(fmt, args);
        m.status = 1;
    }

    fn move(m: *Mover, src: []const u8, dst_given: []const u8) void {
        const ctx = m.ctx;
        const src_trim = std.mem.trimEnd(u8, src, "/\\");
        // Windows (MSYS2's rule, fsmode.exeFile): `mv prog x` moves `prog.exe` when that is all
        // there is; a program (a file the system can load) keeps being one: the new name gets
        // `.exe`; a destination `x` that is not there while `x.exe` is, is `x.exe`
        const found = fsmode.exeFile(ctx.io, ctx.arena, ctx.cwd, if (src_trim.len == 0) src else src_trim);
        const src_path = found.path;
        const sst = ctx.cwd.statFile(ctx.io, src_path, .{ .follow_symlinks = false }) catch |e| {
            m.bad("cannot stat '{s}': {s}", .{ src, applet.errText(e) });
            return;
        };
        const dst = blk: {
            if (!fsmode.is_windows or sst.kind == .directory) break :blk dst_given;
            const named = if (found.added) fsmode.programName(ctx.io, ctx.arena, ctx.cwd, src_path, dst_given) else dst_given;
            const resolved = ctx.exe(named);
            // `mv prog.exe prog` takes the `.exe` off (the name `prog` is not another file)
            if (!found.added and std.ascii.eqlIgnoreCase(resolved, src_path)) break :blk named;
            break :blk resolved;
        };
        if (src_trim.len != src.len and sst.kind != .directory) {
            m.bad("cannot stat '{s}': Not a directory", .{src});
            return;
        }
        if (ctx.cwd.statFile(ctx.io, dst, .{ .follow_symlinks = false })) |dst_st| {
            if (m.no_clobber) return;
            if (m.update) {
                const through = ctx.cwd.statFile(ctx.io, dst, .{}) catch dst_st;
                if (sst.mtime.nanoseconds <= through.mtime.nanoseconds) return;
            }
            if (dst_st.inode == sst.inode and dst_st.kind == sst.kind and dst_st.size == sst.size) {
                m.bad("'{s}' and '{s}' are the same file", .{ src, dst });
                return;
            }
            // a symbolic link moved onto the file it points to would end as a link to itself
            if (sst.kind == .sym_link and dst_st.kind != .sym_link) {
                if (ctx.cwd.statFile(ctx.io, src_path, .{})) |target| {
                    if (target.inode == dst_st.inode and target.kind == dst_st.kind) {
                        m.bad("'{s}' and '{s}' are the same file", .{ src, dst });
                        return;
                    }
                } else |_| {}
            }
            if (dst_st.kind == .directory and sst.kind != .directory) {
                m.bad("cannot overwrite directory '{s}' with non-directory", .{dst});
                return;
            }
            if (dst_st.kind != .directory and sst.kind == .directory) {
                m.bad("cannot overwrite non-directory '{s}' with directory '{s}'", .{ dst, src });
                return;
            }
        } else |_| {}
        // `mv file name/`: Windows' calls drop the trailing separator, the answer must be the same everywhere
        if (sst.kind != .directory and dst.len > 0 and std.fs.path.isSep(dst[dst.len - 1])) {
            m.bad("cannot move '{s}' to '{s}': Not a directory", .{ src, dst });
            return;
        }
        // a rename of or onto `.` or `..` fails: Linux says EBUSY, macOS EINVAL, which zig's std
        // takes for a caller's bug and panics on; the answer is Linux's on every OS, and comes
        // before the subdirectory check, as GNU mv's does (a non-directory onto a `.` target
        // that is there is refused above, as a directory)
        if (dotName(src_path) or dotName(dst)) {
            m.bad("cannot move '{s}' to '{s}': {s}", .{ src, dst, applet.errText(error.FileBusy) });
            return;
        }
        if (sst.kind == .directory and m.copier.isInside(src_path, dst)) {
            m.bad("cannot move '{s}' to a subdirectory of itself, '{s}'", .{ src, dst });
            return;
        }
        // Windows will not rename a file that has the read-only attribute, nor over one: the attribute
        // is taken off for the rename (a unix rename does not look at the file's mode) and put back
        var restore_ro = false;
        if (fsmode.is_windows and sst.kind == .file) {
            if (fsmode.winAttrs(ctx.io, ctx.arena, ctx.cwd, src_path)) |a| {
                if (a & 1 != 0) {
                    fsmode.setMode(ctx, src_path, 0o666) catch {};
                    restore_ro = true;
                }
            } else |_| {}
        }
        if (fsmode.is_windows and sst.kind != .directory) {
            if (fsmode.winAttrs(ctx.io, ctx.arena, ctx.cwd, dst)) |a| {
                if (a & 1 != 0) fsmode.setMode(ctx, dst, 0o666) catch {};
            } else |_| {}
        }
        ctx.cwd.rename(src_path, ctx.cwd, dst, ctx.io) catch |e| switch (e) {
            error.CrossDevice => {
                if (restore_ro) fsmode.setMode(ctx, src_path, 0o444) catch {};
                return m.copyAndRemove(src, src_path, dst);
            },
            else => {
                if (restore_ro) fsmode.setMode(ctx, src_path, 0o444) catch {};
                m.bad("cannot move '{s}' to '{s}': {s}", .{ src, dst, applet.errText(e) });
                return;
            },
        };
        if (restore_ro) fsmode.setMode(ctx, dst, 0o444) catch {};
        m.said(src, dst);
    }

    fn said(m: *Mover, src: []const u8, dst: []const u8) void {
        if (m.verbose) m.ctx.out.print("renamed '{s}' -> '{s}'\n", .{ src, dst }) catch {};
    }

    fn copyAndRemove(m: *Mover, src: []const u8, src_path: []const u8, dst: []const u8) void {
        const ctx = m.ctx;
        var c = fscopy.Copier.init(ctx, .{ .recursive = true, .deref = .never, .preserve_mode = true, .preserve_times = true, .preserve_links = true });
        c.copy(src_path, dst, 0);
        if (c.status != 0) {
            m.status = 1;
            return;
        }
        var r: fsremove.Remover = .{ .ctx = ctx };
        r.removeTree(src_path);
        if (r.status != 0) {
            m.status = 1;
            return;
        }
        m.said(src, dst);
    }
};

pub fn run(ctx: *applet.Ctx, args: []const []const u8) anyerror!u8 {
    var p: opts.Parser = .{ .args = args, .shorts = "fiunvt:T", .longs = &longs, .permute = true };
    var m: Mover = .{ .ctx = ctx, .no_clobber = false, .update = false, .verbose = false, .copier = fscopy.Copier.init(ctx, .{}) };
    var target: ?[]const u8 = null;
    var no_target = false;
    while (p.next(ctx.arena) catch |e| return p.report(ctx, e)) |o| switch (o.short) {
        'f', 'i' => {},
        'n' => m.no_clobber = true,
        'u' => m.update = true,
        'v' => m.verbose = true,
        't' => target = o.arg.?,
        'T' => no_target = true,
        else => unreachable,
    };
    const operands = p.rest();
    if (target != null and no_target) return ctx.usage("cannot combine --target-directory and --no-target-directory", .{});
    if (target) |dir| {
        if (operands.len == 0) return ctx.usage("missing file operand", .{});
        return moveInto(&m, operands, dir);
    }
    switch (operands.len) {
        0 => return ctx.usage("missing file operand", .{}),
        1 => return ctx.usage("missing destination file operand after '{s}'", .{operands[0]}),
        else => {},
    }
    if (no_target) {
        if (operands.len != 2) return ctx.usage("extra operand '{s}'", .{operands[2]});
        m.move(operands[0], operands[1]);
        return m.status;
    }
    const dst = operands[operands.len - 1];
    const sources = operands[0 .. operands.len - 1];
    if (isDir(ctx, dst)) return moveInto(&m, sources, dst);
    if (sources.len > 1) {
        ctx.warn("target '{s}' is not a directory", .{dst});
        return 1;
    }
    m.move(sources[0], dst);
    return m.status;
}

fn isDir(ctx: *applet.Ctx, path: []const u8) bool {
    const st = ctx.cwd.statFile(ctx.io, path, .{}) catch return false;
    return st.kind == .directory;
}

/// The last name of the path is `.` or `..` (trailing separators aside).
fn dotName(path: []const u8) bool {
    var end = path.len;
    while (end > 1 and std.fs.path.isSep(path[end - 1])) end -= 1;
    var start = end;
    while (start > 0 and !std.fs.path.isSep(path[start - 1])) start -= 1;
    const last = path[start..end];
    return std.mem.eql(u8, last, ".") or std.mem.eql(u8, last, "..");
}

test dotName {
    for ([_][]const u8{ ".", "..", "d/.", "d/..", "./", "d/./", "/." }) |p| try testing.expect(dotName(p));
    for ([_][]const u8{ "", "/", "a", ".a", "a.", "...", "d/.a", "./a", "../a" }) |p| try testing.expect(!dotName(p));
}

fn moveInto(m: *Mover, sources: []const []const u8, dir: []const u8) u8 {
    const ctx = m.ctx;
    if (!isDir(ctx, dir)) {
        ctx.warn("target '{s}' is not a directory", .{dir});
        return 1;
    }
    for (sources) |s| {
        // Windows: into a directory a program keeps the name the file has (`prog.exe`)
        const base = std.fs.path.basename(if (s.len == 0 or std.fs.path.isSep(s[s.len - 1])) s else ctx.exe(s));
        if (base.len == 0) {
            m.bad("cannot move '{s}' into '{s}'", .{ s, dir });
            continue;
        }
        const d = fsmode.joinPath(ctx.arena, dir, base) catch |e| {
            ctx.warn("{s}", .{applet.errText(e)});
            return 1;
        };
        m.move(s, d);
    }
    return m.status;
}

test "mv's cases" {
    try @import("casetest.zig").run(@embedFile("testdata/mv.cases"), &run);
}

const testing = std.testing;
const builtin = @import("builtin");
const fsmode = @import("fsmode.zig");
const fstest = @import("fstest.zig");

test "a rename keeps the inode, the mode and the times" {
    if (builtin.os.tag == .windows) return error.SkipZigTest;
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const d = tmp.dir;
    try d.writeFile(testing.io, .{ .sub_path = "a", .data = "A" });
    try fsmode.setPermsAt(testing.io, d, "a", 0o751);
    try d.setTimestamps(testing.io, "a", .{ .modify_timestamp = .{ .new = .{ .nanoseconds = 3_000_000_000 } } });
    const before = try d.statFile(testing.io, "a", .{});
    const r = try fstest.run(arena, d, &run, "mv", &.{ "a", "b" }, "");
    try testing.expectEqual(@as(u8, 0), r.status);
    const after = try d.statFile(testing.io, "b", .{});
    try testing.expectEqual(before.inode, after.inode);
    try testing.expectEqual(@as(u32, 0o751), try fstest.modeAt(d, "b"));
    try testing.expectEqual(@as(i96, 3_000_000_000), after.mtime.nanoseconds);
}

test "across file systems (the copy and remove step): a tree, links, modes, times" {
    if (builtin.os.tag == .windows) return error.SkipZigTest;
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const d = tmp.dir;
    try d.createDirPath(testing.io, "src/sub");
    try d.writeFile(testing.io, .{ .sub_path = "src/f", .data = "F" });
    try d.writeFile(testing.io, .{ .sub_path = "src/sub/g", .data = "G" });
    try fsmode.setPermsAt(testing.io, d, "src/f", 0o751);
    try d.hardLink("src/f", d, "src/sub/h", testing.io, .{});
    try d.symLink(testing.io, "f", "src/sl", .{});
    try d.setTimestamps(testing.io, "src/sub/g", .{ .modify_timestamp = .{ .new = .{ .nanoseconds = 4_000_000_000 } } });
    var out: Io.Writer.Allocating = .init(arena);
    var err: Io.Writer.Allocating = .init(arena);
    const env = try arena.create(std.process.Environ.Map);
    env.* = .init(arena);
    var in: Io.Reader = .fixed("");
    var ctx: applet.Ctx = .{ .io = testing.io, .arena = arena, .env = env, .name = "mv", .in = &in, .out = &out.writer, .err = &err.writer, .cwd = d };
    var m: Mover = .{ .ctx = &ctx, .no_clobber = false, .update = false, .verbose = true, .copier = fscopy.Copier.init(&ctx, .{}) };
    m.copyAndRemove("src", "src", "dst");
    try testing.expectEqual(@as(u8, 0), m.status);
    try testing.expectError(error.FileNotFound, d.statFile(testing.io, "src", .{}));
    try testing.expectEqualStrings("F", try d.readFileAlloc(testing.io, "dst/f", arena, .unlimited));
    try testing.expectEqual(@as(u32, 0o751), try fstest.modeAt(d, "dst/f"));
    try testing.expectEqual(@as(i96, 4_000_000_000), (try d.statFile(testing.io, "dst/sub/g", .{})).mtime.nanoseconds);
    try testing.expectEqual(@as(Io.File.NLink, 2), (try d.statFile(testing.io, "dst/f", .{})).nlink);
    var buf: [8]u8 = undefined;
    try testing.expectEqualStrings("f", buf[0..try d.readLink(testing.io, "dst/sl", &buf)]);
    try testing.expectEqualStrings("renamed 'src' -> 'dst'\n", out.written());
}

const Io = std.Io;
