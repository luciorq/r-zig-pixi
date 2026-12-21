//! fsremove: removing files and trees, the engine of rm and of mv when a
//! rename had to be a copy. std only.
//!
//! `removeTree` unlinks a file or symbolic link, and a directory with all
//! it holds, children first, never following a symbolic link. A failure
//! is reported as `cannot remove 'path': reason` on `ctx.err`, sets
//! `status` to 1 and the rest is still tried (rm's way). A directory with
//! no write permission cannot lose its entries: that is an error, as with
//! rm. Windows: a file with the read-only attribute loses it first, as an
//! unlink on unix does not care for the file's own mode.
const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;
const applet = @import("applet.zig");
const fsmode = @import("fsmode.zig");

pub const Remover = struct {
    ctx: *applet.Ctx,
    verbose: bool = false,
    status: u8 = 0,
    /// The name to say in place of the path just given, for an operand that was
    /// found by the `.exe` rule (`prog` for `prog.exe`); null otherwise.
    label: ?[]const u8 = null,

    fn bad(r: *Remover, path: []const u8, e: anyerror) void {
        r.ctx.warn("cannot remove '{s}': {s}", .{ r.label orelse path, applet.errText(e) });
        r.status = 1;
    }

    /// One non-directory (a file, a symbolic link, anything else).
    pub fn removeFile(r: *Remover, path: []const u8) void {
        const ctx = r.ctx;
        ctx.cwd.deleteFile(ctx.io, path) catch |e| {
            if (builtin.os.tag == .windows and (e == error.AccessDenied or e == error.PermissionDenied)) {
                if (fsmode.setMode(ctx, path, 0o666)) |_| {
                    if (ctx.cwd.deleteFile(ctx.io, path)) |_| {
                        r.said(path, false);
                        return;
                    } else |e2| return r.bad(path, e2);
                } else |_| {}
            }
            // a symbolic link to a directory on Windows is removed as a directory
            if (builtin.os.tag == .windows and e == error.IsDir) {
                if (ctx.cwd.deleteDir(ctx.io, path)) |_| {
                    r.said(path, false);
                    return;
                } else |e2| return r.bad(path, e2);
            }
            return r.bad(path, e);
        };
        r.said(path, false);
    }

    /// An empty directory.
    pub fn removeEmptyDir(r: *Remover, path: []const u8) void {
        r.ctx.cwd.deleteDir(r.ctx.io, path) catch |e| return r.bad(path, e);
        r.said(path, true);
    }

    fn said(r: *Remover, path: []const u8, dir: bool) void {
        if (r.verbose) r.ctx.out.print("removed {s}'{s}'\n", .{ if (dir) "directory " else "", r.label orelse path }) catch {};
    }

    /// `path` and, when it is a directory (not a link to one), all below.
    pub fn removeTree(r: *Remover, path: []const u8) void {
        const ctx = r.ctx;
        const st = ctx.cwd.statFile(ctx.io, path, .{ .follow_symlinks = false }) catch |e| return r.bad(path, e);
        if (st.kind != .directory) return r.removeFile(path);
        var names: std.ArrayList([]const u8) = .empty;
        {
            var dir = ctx.cwd.openDir(ctx.io, path, .{ .iterate = true, .follow_symlinks = false }) catch |e| return r.bad(path, e);
            defer dir.close(ctx.io);
            var it = dir.iterate();
            while (true) {
                const entry = (it.next(ctx.io) catch |e| {
                    r.bad(path, e);
                    break;
                }) orelse break;
                const dup = ctx.arena.dupe(u8, entry.name) catch return r.bad(path, error.OutOfMemory);
                names.append(ctx.arena, dup) catch return r.bad(path, error.OutOfMemory);
            }
        }
        for (names.items) |name| {
            const child = fsmode.joinPath(ctx.arena, path, name) catch return r.bad(path, error.OutOfMemory);
            r.removeTree(child);
        }
        r.removeEmptyDir(path);
    }
};

test "a tree, a link in it, a read-only file" {
    if (builtin.os.tag == .windows) return error.SkipZigTest;
    const testing = std.testing;
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const io = testing.io;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.createDirPath(io, "keep/inner");
    try tmp.dir.writeFile(io, .{ .sub_path = "keep/inner/f", .data = "precious" });
    try tmp.dir.createDirPath(io, "t/u");
    try tmp.dir.writeFile(io, .{ .sub_path = "t/u/f", .data = "x" });
    try fsmode.setPermsAt(io, tmp.dir, "t/u/f", 0o444);
    try tmp.dir.symLink(io, "../keep", "t/lnk", .{});
    var out: Io.Writer.Allocating = .init(arena);
    var err: Io.Writer.Allocating = .init(arena);
    const env = try arena.create(std.process.Environ.Map);
    env.* = .init(arena);
    var in: Io.Reader = .fixed("");
    var ctx: applet.Ctx = .{ .io = io, .arena = arena, .env = env, .name = "rm", .in = &in, .out = &out.writer, .err = &err.writer, .cwd = tmp.dir };
    var r: Remover = .{ .ctx = &ctx, .verbose = true };
    r.removeTree("t");
    try testing.expectEqual(@as(u8, 0), r.status);
    try testing.expectError(error.FileNotFound, tmp.dir.statFile(io, "t", .{}));
    // the link was removed, not followed
    try testing.expectEqualStrings("precious", try tmp.dir.readFileAlloc(io, "keep/inner/f", arena, .unlimited));
    try testing.expect(std.mem.indexOf(u8, out.written(), "removed directory 't/u'\n") != null);
    try testing.expect(std.mem.indexOf(u8, out.written(), "removed 't/lnk'\n") != null);
    // a missing path is an error
    var r2: Remover = .{ .ctx = &ctx };
    r2.removeTree("nothing");
    try testing.expectEqual(@as(u8, 1), r2.status);
}
