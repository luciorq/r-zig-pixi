//! install: copy files and make directories with a given mode (the BSD and
//! GNU install of makefiles). `install SRC DST`, `install SRC... DIR`,
//! `install -t DIR SRC...`, `install -T SRC DST`, `install -d DIR...`.
//!
//! Options: -c (ignored, as GNU), -C (do nothing to a destination that
//! already has the same content and mode), -d (make the operands as
//! directories, with their parents), -D (make the leading directories of
//! the destination, and with -t the target directory), -m MODE (octal or
//! symbolic, see fsmode.zig; symbolic modes start from 0; default 0755;
//! the mode is exact, the umask is not applied), -o OWNER and -g GROUP
//! (only when they name the current user and group: nothing can be
//! changed, anything else is status 2), -p (the source's access and
//! modification times), -t DIR, -T, -v (prints `removed 'dst'` before an old file is replaced, `'src' -> 'dst'`, and
//! `install: creating directory 'x'` for each directory made); long forms
//! --directory --compare --mode= --owner= --group= --preserve-timestamps
//! --target-directory= --no-target-directory --verbose. -s (--strip) is
//! status 2: there is no strip program here. Any other option (-b, -S, -Z,
//! -U, ...) is status 2.
//!
//! An existing destination is removed first and made again (so its old
//! links keep the old content). The source is followed if it is a symbolic
//! link; a directory source is an error (status 1). Directories made
//! on the way get 0777 (-d) or 0755 (-D) less the umask and at least
//! u+wx. Windows: modes are the read-only attribute; owners and groups
//! are accepted when they name the user in USER or USERNAME.
//!
//! Windows, MSYS2's `.exe` rule (fsmode.exeFile, one function for every applet): as `cp`: `install prog
//!   d/` makes `d/prog.exe`. Linux and macOS: `prog` is never `prog.exe`.
const std = @import("std");
const Io = std.Io;
const applet = @import("applet.zig");
const opts = @import("opts.zig");
const fsmode = @import("fsmode.zig");
const fscopy = @import("fscopy.zig");

const longs = [_]opts.Long{
    .{ .name = "directory", .short = 'd' },
    .{ .name = "compare", .short = 'C' },
    .{ .name = "mode", .arg = true, .short = 'm' },
    .{ .name = "owner", .arg = true, .short = 'o' },
    .{ .name = "group", .arg = true, .short = 'g' },
    .{ .name = "preserve-timestamps", .short = 'p' },
    .{ .name = "target-directory", .arg = true, .short = 't' },
    .{ .name = "no-target-directory", .short = 'T' },
    .{ .name = "verbose", .short = 'v' },
    .{ .name = "strip", .short = 's' },
};

const Installer = struct {
    ctx: *applet.Ctx,
    mode: u32 = 0o755,
    compare: bool = false,
    preserve_times: bool = false,
    verbose: bool = false,
    umask: u32,
    status: u8 = 0,

    fn bad(i: *Installer, comptime fmt: []const u8, args: anytype) void {
        i.ctx.warn(fmt, args);
        i.status = 1;
    }

    fn isDir(i: *Installer, path: []const u8) bool {
        const st = i.ctx.cwd.statFile(i.ctx.io, path, .{}) catch return false;
        return st.kind == .directory;
    }

    /// `path` as a directory, its missing parents made first with
    /// `parent_mode` (before the umask); `final` is the mode of `path` itself
    /// (an existing directory gets it too), null to leave the default.
    fn makeDir(i: *Installer, path: []const u8, parent_mode: u32, final: ?u32, last: bool) !void {
        const ctx = i.ctx;
        if (i.isDir(path)) {
            if (last) if (final) |m| try fsmode.setMode(ctx, path, m);
            return;
        }
        ctx.cwd.createDir(ctx.io, path, fsmode.perms(if (last and final != null) 0o700 else parent_mode)) catch |e| switch (e) {
            error.FileNotFound => {
                const trimmed = std.mem.trimEnd(u8, path, "/\\");
                const parent = std.fs.path.dirname(trimmed) orelse return e;
                if (parent.len == 0) return e;
                try i.makeDir(parent, parent_mode, null, false);
                ctx.cwd.createDir(ctx.io, path, fsmode.perms(if (last and final != null) 0o700 else parent_mode)) catch |e2| {
                    if (e2 == error.PathAlreadyExists and i.isDir(path)) return;
                    return e2;
                };
            },
            error.PathAlreadyExists => if (!i.isDir(path)) return e else return,
            else => return e,
        };
        if (i.verbose) ctx.out.print("{s}: creating directory '{s}'\n", .{ ctx.name, path }) catch {};
        if (last and final != null) {
            try fsmode.setMode(ctx, path, final.?);
        } else if (i.umask & 0o300 != 0) {
            try fsmode.setMode(ctx, path, (parent_mode & ~i.umask) | 0o300);
        }
    }

    fn sameContent(i: *Installer, src: []const u8, dst: []const u8) bool {
        const ctx = i.ctx;
        const a = ctx.cwd.readFileAlloc(ctx.io, src, ctx.arena, .unlimited) catch return false;
        const b = ctx.cwd.readFileAlloc(ctx.io, dst, ctx.arena, .unlimited) catch return false;
        return std.mem.eql(u8, a, b);
    }

    fn file(i: *Installer, src_given: []const u8, dst_given: []const u8) void {
        const ctx = i.ctx;
        // Windows, as cp (fsmode.exeFile): `install prog x` installs `prog.exe` as `x.exe`
        const found = fsmode.exeFile(ctx.io, ctx.arena, ctx.cwd, src_given);
        const src = found.path;
        const dst = if (!fsmode.is_windows) dst_given else ctx.exe(if (found.added and !fsmode.hasExe(dst_given) and !(dst_given.len > 0 and std.fs.path.isSep(dst_given[dst_given.len - 1])))
            fsmode.withExe(ctx.arena, dst_given) catch dst_given
        else
            dst_given);
        const sst = ctx.cwd.statFile(ctx.io, src, .{}) catch |e| {
            i.bad("cannot stat '{s}': {s}", .{ src, applet.errText(e) });
            return;
        };
        if (sst.kind == .directory) {
            i.bad("omitting directory '{s}'", .{src});
            return;
        }
        if (ctx.cwd.statFile(ctx.io, dst, .{ .follow_symlinks = false })) |dlst| {
            const dst_st = if (dlst.kind == .sym_link) (ctx.cwd.statFile(ctx.io, dst, .{}) catch dlst) else dlst;
            if (dst_st.kind == .directory) {
                i.bad("cannot overwrite directory '{s}' with non-directory", .{dst});
                return;
            }
            if (dst_st.inode == sst.inode and dst_st.size == sst.size and dst_st.mtime.nanoseconds == sst.mtime.nanoseconds) {
                i.bad("'{s}' and '{s}' are the same file", .{ src, dst });
                return;
            }
            if (i.compare and dst_st.kind == .file and dst_st.size == sst.size and
                (fsmode.modeAt(ctx.io, ctx.arena, ctx.cwd, dst, dst_st) & 0o7777) == i.mode and i.sameContent(src, dst)) return;
            ctx.cwd.deleteFile(ctx.io, dst) catch |e| {
                i.bad("cannot remove '{s}': {s}", .{ dst, applet.errText(e) });
                return;
            };
            if (i.verbose) ctx.out.print("removed '{s}'\n", .{dst}) catch {};
        } else |_| {}
        const in = ctx.cwd.openFile(ctx.io, src, .{}) catch |e| {
            i.bad("cannot open '{s}' for reading: {s}", .{ src, applet.errText(e) });
            return;
        };
        defer in.close(ctx.io);
        const out = ctx.cwd.createFile(ctx.io, dst, .{ .permissions = fsmode.perms(0o600), .exclusive = true }) catch |e| {
            i.bad("cannot create regular file '{s}': {s}", .{ dst, applet.errText(e) });
            return;
        };
        var failed = false;
        fscopy.copyData(ctx.io, in, out) catch |e| {
            i.bad("error copying '{s}' to '{s}': {s}", .{ src, dst, applet.errText(e) });
            failed = true;
        };
        out.close(ctx.io);
        if (failed) return;
        if (i.preserve_times) {
            const at: Io.File.SetTimestamp = .init(sst.atime);
            fsmode.setTimes(ctx, dst, at, .{ .new = sst.mtime }, true) catch |e| i.bad("cannot set times of '{s}': {s}", .{ dst, applet.errText(e) });
        }
        fsmode.setMode(ctx, dst, i.mode) catch |e| {
            i.bad("cannot set permissions of '{s}': {s}", .{ dst, applet.errText(e) });
            return;
        };
        if (i.verbose) ctx.out.print("'{s}' -> '{s}'\n", .{ src, dst }) catch {};
    }
};

pub fn run(ctx: *applet.Ctx, args: []const []const u8) anyerror!u8 {
    var p: opts.Parser = .{ .args = args, .shorts = "cCdDg:m:o:pst:Tv", .longs = &longs, .permute = true };
    var ins: Installer = .{ .ctx = ctx, .umask = fsmode.umask() };
    var make_dirs = false; // -d
    var leading = false; // -D
    var mode_text: ?[]const u8 = null;
    var target: ?[]const u8 = null;
    var no_target = false;
    while (p.next(ctx.arena) catch |e| return p.report(ctx, e)) |o| switch (o.short) {
        'c' => {},
        'C' => ins.compare = true,
        'd' => make_dirs = true,
        'D' => leading = true,
        'm' => mode_text = o.arg.?,
        'o' => if (!fsmode.isCurrentUser(ctx, o.arg.?)) return ctx.usage("-o: '{s}' is not the current user: ownership cannot be changed", .{o.arg.?}),
        'g' => if (!fsmode.isCurrentGroup(ctx, o.arg.?)) return ctx.usage("-g: '{s}' is not the current group: ownership cannot be changed", .{o.arg.?}),
        'p' => ins.preserve_times = true,
        's' => return ctx.usage("-s: there is no strip program here", .{}),
        't' => target = o.arg.?,
        'T' => no_target = true,
        'v' => ins.verbose = true,
        else => unreachable,
    };
    const operands = p.rest();
    if (mode_text) |t| {
        const spec = fsmode.parse(ctx.arena, t) catch |e| switch (e) {
            error.InvalidMode => return ctx.fail("invalid mode '{s}'", .{t}),
            else => |other| return other,
        };
        ins.mode = fsmode.apply(spec, 0, make_dirs, 0);
    }
    if (target != null and no_target) return ctx.usage("cannot combine --target-directory and --no-target-directory", .{});

    if (make_dirs) {
        if (operands.len == 0) return ctx.usage("missing file operand", .{});
        for (operands) |d| {
            ins.makeDir(d, 0o777, ins.mode, true) catch |e| ins.bad("cannot create directory '{s}': {s}", .{ d, applet.errText(if (e == error.BadPathName) error.FileNotFound else e) });
        }
        return ins.status;
    }

    if (target) |dir| {
        if (operands.len == 0) return ctx.usage("missing file operand", .{});
        if (leading) ins.makeDir(dir, 0o755, null, true) catch |e| {
            return ctx.fail("cannot create directory '{s}': {s}", .{ dir, applet.errText(e) });
        };
        return installInto(&ins, operands, dir);
    }
    switch (operands.len) {
        0 => return ctx.usage("missing file operand", .{}),
        1 => return ctx.usage("missing destination file operand after '{s}'", .{operands[0]}),
        else => {},
    }
    if (no_target) {
        if (operands.len != 2) return ctx.usage("extra operand '{s}'", .{operands[2]});
        return installTo(&ins, operands[0], operands[1], leading);
    }
    const last = operands[operands.len - 1];
    if (ins.isDir(last)) return installInto(&ins, operands[0 .. operands.len - 1], last);
    if (operands.len > 2) {
        ctx.warn("target '{s}' is not a directory", .{last});
        return 1;
    }
    return installTo(&ins, operands[0], last, leading);
}

fn installInto(ins: *Installer, sources: []const []const u8, dir: []const u8) u8 {
    const ctx = ins.ctx;
    if (!ins.isDir(dir)) {
        ctx.warn("target '{s}' is not a directory", .{dir});
        return 1;
    }
    for (sources) |s| {
        const base = std.fs.path.basename(s);
        const d = fsmode.joinPath(ctx.arena, dir, base) catch |e| return ctx.fail("{s}", .{applet.errText(e)});
        ins.file(s, d);
    }
    return ins.status;
}

fn installTo(ins: *Installer, src: []const u8, dst: []const u8, leading: bool) u8 {
    const ctx = ins.ctx;
    if (leading) {
        if (std.fs.path.dirname(dst)) |parent| {
            if (parent.len != 0) ins.makeDir(parent, 0o755, null, true) catch |e| {
                return ctx.fail("cannot create directory '{s}': {s}", .{ parent, applet.errText(e) });
            };
        }
    }
    ins.file(src, dst);
    return ins.status;
}

test "install's cases" {
    try @import("casetest.zig").run(@embedFile("testdata/install.cases"), &run);
}

const testing = std.testing;
const builtin = @import("builtin");
const fstest = @import("fstest.zig");

test "modes of files and directories made" {
    if (builtin.os.tag == .windows) return error.SkipZigTest;
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const d = tmp.dir;
    const um = fsmode.umask();
    try d.writeFile(testing.io, .{ .sub_path = "a", .data = "content a" });
    try fsmode.setPermsAt(testing.io, d, "a", 0o600);
    var r = try fstest.run(arena, d, &run, "install", &.{ "a", "b" }, "");
    try testing.expectEqual(@as(u8, 0), r.status);
    try testing.expectEqual(@as(u32, 0o755), try fstest.modeAt(d, "b"));
    r = try fstest.run(arena, d, &run, "install", &.{ "-m", "640", "a", "c" }, "");
    try testing.expectEqual(@as(u32, 0o640), try fstest.modeAt(d, "c"));
    r = try fstest.run(arena, d, &run, "install", &.{ "-m", "u=rwx,g=rx,o=", "a", "e" }, "");
    try testing.expectEqual(@as(u32, 0o750), try fstest.modeAt(d, "e"));
    r = try fstest.run(arena, d, &run, "install", &.{ "-m", "4755", "a", "suid" }, "");
    try testing.expectEqual(@as(u32, 0o4755), try fstest.modeAt(d, "suid"));
    r = try fstest.run(arena, d, &run, "install", &.{ "-m", "0", "a", "zero" }, "");
    try testing.expectEqual(@as(u32, 0), try fstest.modeAt(d, "zero"));
    // an existing destination (read-only too) is replaced, with the new mode
    r = try fstest.run(arena, d, &run, "install", &.{ "-m", "400", "a", "ro" }, "");
    r = try fstest.run(arena, d, &run, "install", &.{ "-m", "644", "a", "ro" }, "");
    try testing.expectEqual(@as(u8, 0), r.status);
    try testing.expectEqual(@as(u32, 0o644), try fstest.modeAt(d, "ro"));
    try testing.expectEqualStrings("content a", try d.readFileAlloc(testing.io, "ro", arena, .unlimited));
    // -d: the parents get 0777 less the umask, the last one the mode
    r = try fstest.run(arena, d, &run, "install", &.{ "-d", "x/y/z" }, "");
    try testing.expectEqual(@as(u8, 0), r.status);
    try testing.expectEqual(@as(u32, (0o777 & ~um) | 0o300), try fstest.modeAt(d, "x"));
    try testing.expectEqual(@as(u32, (0o777 & ~um) | 0o300), try fstest.modeAt(d, "x/y"));
    try testing.expectEqual(@as(u32, 0o755), try fstest.modeAt(d, "x/y/z"));
    r = try fstest.run(arena, d, &run, "install", &.{ "-d", "-m", "700", "q" }, "");
    try testing.expectEqual(@as(u32, 0o700), try fstest.modeAt(d, "q"));
    // -d on an existing directory sets its mode
    r = try fstest.run(arena, d, &run, "install", &.{ "-d", "-m", "750", "q" }, "");
    try testing.expectEqual(@as(u32, 0o750), try fstest.modeAt(d, "q"));
    // -D: the leading directories
    r = try fstest.run(arena, d, &run, "install", &.{ "-D", "a", "n/m/o/f" }, "");
    try testing.expectEqual(@as(u8, 0), r.status);
    try testing.expectEqual(@as(u32, (0o755 & ~um) | 0o300), try fstest.modeAt(d, "n/m"));
    try testing.expectEqual(@as(u32, 0o755), try fstest.modeAt(d, "n/m/o/f"));
    try testing.expectEqualStrings("content a", try d.readFileAlloc(testing.io, "n/m/o/f", arena, .unlimited));
    // -t and -D together make the target directory
    r = try fstest.run(arena, d, &run, "install", &.{ "-D", "-t", "tdir/sub", "a", "b" }, "");
    try testing.expectEqual(@as(u8, 0), r.status);
    _ = try d.statFile(testing.io, "tdir/sub/a", .{});
    _ = try d.statFile(testing.io, "tdir/sub/b", .{});
}

test "-p keeps the times, -C leaves an identical file alone, -v output" {
    if (builtin.os.tag == .windows) return error.SkipZigTest;
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const d = tmp.dir;
    try d.writeFile(testing.io, .{ .sub_path = "a", .data = "A" });
    try d.setTimestamps(testing.io, "a", .{ .access_timestamp = .{ .new = .{ .nanoseconds = 5_000_000_000 } }, .modify_timestamp = .{ .new = .{ .nanoseconds = 1_000_000_000 } } });
    var r = try fstest.run(arena, d, &run, "install", &.{ "-p", "a", "p" }, "");
    try testing.expectEqual(@as(u8, 0), r.status);
    const st = try d.statFile(testing.io, "p", .{});
    try testing.expectEqual(@as(i96, 1_000_000_000), st.mtime.nanoseconds);
    r = try fstest.run(arena, d, &run, "install", &.{ "-p", "-C", "a", "p" }, "");
    try d.setTimestamps(testing.io, "p", .{ .modify_timestamp = .{ .new = .{ .nanoseconds = 9_000_000_000 } } });
    r = try fstest.run(arena, d, &run, "install", &.{ "-C", "a", "p" }, "");
    try testing.expectEqual(@as(u8, 0), r.status);
    try testing.expectEqual(@as(i96, 9_000_000_000), (try d.statFile(testing.io, "p", .{})).mtime.nanoseconds);
    // different content: replaced
    try d.writeFile(testing.io, .{ .sub_path = "a", .data = "B" });
    r = try fstest.run(arena, d, &run, "install", &.{ "-C", "a", "p" }, "");
    try testing.expectEqualStrings("B", try d.readFileAlloc(testing.io, "p", arena, .unlimited));
    r = try fstest.run(arena, d, &run, "install", &.{ "-v", "a", "p" }, "");
    try testing.expectEqualStrings("removed 'p'\n'a' -> 'p'\n", r.out);
    r = try fstest.run(arena, d, &run, "install", &.{ "-vd", "v1/v2" }, "");
    try testing.expectEqualStrings("install: creating directory 'v1'\ninstall: creating directory 'v1/v2'\n", r.out);
    r = try fstest.run(arena, d, &run, "install", &.{ "-vD", "a", "w1/w2/f" }, "");
    try testing.expectEqualStrings("install: creating directory 'w1'\ninstall: creating directory 'w1/w2'\n'a' -> 'w1/w2/f'\n", r.out);
}

test "-o and -g: the current user and group, nothing else" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "a", .data = "A" });
    // fstest's environment has USER=rzig-test-user
    var r = try fstest.run(arena, tmp.dir, &run, "install", &.{ "-o", "rzig-test-user", "a", "b" }, "");
    try testing.expectEqual(@as(u8, 0), r.status);
    r = try fstest.run(arena, tmp.dir, &run, "install", &.{ "-g", "rzig-test-user", "a", "c" }, "");
    try testing.expectEqual(@as(u8, 0), r.status);
    r = try fstest.run(arena, tmp.dir, &run, "install", &.{ "-o", "somebody-else", "a", "d" }, "");
    try testing.expectEqual(@as(u8, 2), r.status);
    r = try fstest.run(arena, tmp.dir, &run, "install", &.{ "-g", "somegroup", "a", "d" }, "");
    try testing.expectEqual(@as(u8, 2), r.status);
    try testing.expectError(error.FileNotFound, tmp.dir.statFile(testing.io, "d", .{}));
    if (fsmode.euid()) |e| {
        const num = try std.fmt.allocPrint(arena, "{d}", .{e});
        r = try fstest.run(arena, tmp.dir, &run, "install", &.{ "-o", num, "a", "e" }, "");
        try testing.expectEqual(@as(u8, 0), r.status);
    }
}
