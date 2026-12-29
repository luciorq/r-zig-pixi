//! chmod: change file modes (POSIX.1-2024 chmod). `chmod MODE FILE...`.
//! MODE is octal or symbolic as fsmode.zig says (comma lists, `ugoa`,
//! `+-=`, `rwxXst`, copies like `g=u`).
//!
//! Options: -R (recurse into directories; symbolic links met on the way
//! are neither followed nor changed, and a command-line link is changed
//! as what it points to and, when that is a directory, entered, as GNU), -v (a line for each file:
//! `mode of 'x' changed from 0640 (rw-r-----) to 0755 (rwxr-xr-x)` or
//! `... retained as 0755 (rwxr-xr-x)`, on stdout), -c (only the changes),
//! -f (no messages about files that cannot be changed; the status is still
//! 1); long forms --recursive --verbose --changes --silent --quiet --reference=RFILE (the mode of RFILE, exactly). As in
//! GNU chmod, an argument that starts with `-` and is made of mode
//! characters (`-w`, `-x`, `-rwx`) is the mode and not an option, up to a
//! `--`. Any other option (-H -L -P, --preserve-root, ...) is
//! status 2. A bad mode is status 1; a missing operand is status 2.
//!
//! Directories keep their set-user-ID and set-group-ID bits unless a
//! symbolic mode names them or a numeric mode has five digits (see
//! fsmode.zig). Windows: only the read-only attribute of a file is
//! changed (from the owner's write bit); directories are left alone. A
//! file's mode there is 0444 (read-only) or 0666, a directory's 0777, and
//! -v and -c show those: `chmod -v 640 f` on a writable file is "retained
//! as 0666 (rw-rw-rw-)", `chmod -v 444 f` is "changed from 0666 to 0444".
//! -R enters directories and changes the files in them.
//!
//! Windows, MSYS2's `.exe` rule (fsmode.exeFile, one function for every applet): `chmod +x prog` is
//!   `prog.exe` when nothing is called `prog`. Linux and macOS: `prog` is never `prog.exe`.
const std = @import("std");
const applet = @import("applet.zig");
const opts = @import("opts.zig");
const fsmode = @import("fsmode.zig");

const Io = std.Io;

const longs = [_]opts.Long{
    .{ .name = "recursive", .short = 'R' },
    .{ .name = "verbose", .short = 'v' },
    .{ .name = "changes", .short = 'c' },
    .{ .name = "silent", .short = 'f' },
    .{ .name = "quiet", .short = 'f' },
    .{ .name = "reference", .arg = true },
};

/// Whether `a` is a mode that starts with a dash (`-w`, `-x`, `-rw,+x`).
fn dashMode(a: []const u8) bool {
    if (a.len < 2 or a[0] != '-' or a[1] == '-') return false;
    for (a[1..]) |c| {
        if (std.mem.indexOfScalar(u8, "rwxXstugoa,+-=01234567", c) == null) return false;
    }
    return true;
}

const Chmod = struct {
    ctx: *applet.Ctx,
    spec: fsmode.Spec,
    umask: u32,
    recursive: bool,
    verbose: bool,
    changes: bool,
    quiet: bool,
    status: u8 = 0,

    fn bad(c: *Chmod, comptime fmt: []const u8, args: anytype) void {
        if (!c.quiet) c.ctx.warn(fmt, args);
        c.status = 1;
    }

    fn describe(c: *Chmod, what: []const u8, path: []const u8, old: u32, new: u32) void {
        const o = fsmode.symbolic(old);
        const n = fsmode.symbolic(new);
        if (std.mem.eql(u8, what, "retained")) {
            c.ctx.out.print("mode of '{s}' retained as {o:0>4} ({s})\n", .{ path, new, &n }) catch {};
        } else {
            c.ctx.out.print("mode of '{s}' changed from {o:0>4} ({s}) to {o:0>4} ({s})\n", .{ path, old, &o, new, &n }) catch {};
        }
    }

    /// `name` in the directory `cx.cwd`, shown as `shown`. A directory is
    /// held open while it is changed and entered, so that removing its
    /// access does not cut off what is below it.
    fn one(c: *Chmod, cx: *applet.Ctx, name: []const u8, shown: []const u8, top: bool) void {
        const lst = (if (name.len == 0) error.FileNotFound else cx.cwd.statFile(cx.io, name, .{ .follow_symlinks = false })) catch |e| {
            c.bad("cannot access '{s}': {s}", .{ shown, applet.errText(e) });
            return;
        };
        if (lst.kind == .sym_link and !top) {
            if (c.verbose) c.ctx.out.print("neither symbolic link '{s}' nor referent has been changed\n", .{shown}) catch {};
            return;
        }
        const st = if (lst.kind == .sym_link) cx.cwd.statFile(cx.io, name, .{}) catch {
            c.bad("cannot operate on dangling symlink '{s}'", .{shown});
            return;
        } else lst;
        const is_dir = st.kind == .directory;
        var held: ?Io.Dir = null;
        defer if (held) |d| d.close(cx.io);
        var names: std.ArrayList([]const u8) = .empty;
        const enter = c.recursive and is_dir; // a link met on the way never gets here (see above)
        // The directory is opened before its mode changes, so that taking
        // away its access does not cut off what is below it. One that cannot
        // be opened yet (mode 000, then `chmod -R u+rwx d`) is changed first
        // and opened after.
        if (enter) held = cx.cwd.openDir(cx.io, name, .{ .iterate = true }) catch null;
        const old = fsmode.modeAt(cx.io, cx.arena, cx.cwd, name, st);
        var new = fsmode.apply(c.spec, old, is_dir, c.umask);
        // Windows has the read-only attribute only: what the new mode becomes there is what -v shows,
        // and a directory keeps its mode
        if (fsmode.is_windows) new = if (is_dir) old else if (new & 0o200 == 0) 0o444 else 0o666;
        if (new == old) {
            if (c.verbose) c.describe("retained", shown, old, new);
        } else if (fsmode.setMode(cx, name, new)) |_| {
            if (c.verbose or c.changes) c.describe("changed", shown, old, new);
        } else |e| {
            c.bad("changing permissions of '{s}': {s}", .{ shown, applet.errText(e) });
        }
        if (enter) {
            if (held == null) held = cx.cwd.openDir(cx.io, name, .{ .iterate = true }) catch |e| blk: {
                c.bad("cannot read directory '{s}': {s}", .{ shown, applet.errText(e) });
                break :blk null;
            };
            if (held) |opened| {
                var it = opened.iterate();
                while (it.next(cx.io) catch null) |entry| {
                    names.append(c.ctx.arena, c.ctx.arena.dupe(u8, entry.name) catch return) catch return;
                }
            }
        }
        if (held) |d| {
            std.mem.sort([]const u8, names.items, {}, lessName);
            var sub = cx.*;
            sub.cwd = d;
            for (names.items) |child| {
                const child_shown = fsmode.joinPath(c.ctx.arena, shown, child) catch return;
                c.one(&sub, child, child_shown, false);
            }
        }
    }
};

fn lessName(_: void, a: []const u8, b: []const u8) bool {
    return std.mem.lessThan(u8, a, b);
}

pub fn run(ctx: *applet.Ctx, args: []const []const u8) anyerror!u8 {
    // a mode that starts with a dash is not an option
    var rest: std.ArrayList([]const u8) = .empty;
    var mode_text: ?[]const u8 = null;
    for (args, 0..) |a, i| {
        if (std.mem.eql(u8, a, "--")) {
            try rest.appendSlice(ctx.arena, args[i..]);
            break;
        }
        if (mode_text == null and dashMode(a)) {
            mode_text = a;
            continue;
        }
        try rest.append(ctx.arena, a);
    }
    var p: opts.Parser = .{ .args = rest.items, .shorts = "Rcvf", .longs = &longs, .permute = true };
    var recursive = false;
    var verbose = false;
    var changes = false;
    var quiet = false;
    var reference: ?[]const u8 = null;
    while (p.next(ctx.arena) catch |e| return p.report(ctx, e)) |o| switch (o.short) {
        'R' => recursive = true,
        'v' => verbose = true,
        'c' => changes = true,
        'f' => quiet = true,
        0 => reference = o.arg.?,
        else => unreachable,
    };
    var operands = p.rest();
    if (reference) |r| {
        // --reference=RFILE: the mode of RFILE, exactly; every operand is a file
        if (mode_text != null) return ctx.usage("a mode and --reference cannot be given together", .{});
        if (operands.len == 0) return ctx.usage("missing operand after '{s}'", .{r});
        const rr = ctx.exe(r);
        const st = ctx.cwd.statFile(ctx.io, rr, .{}) catch |e|
            return ctx.fail("failed to get attributes of '{s}': {s}", .{ r, applet.errText(e) });
        const spec: fsmode.Spec = .{ .numeric = .{ .value = fsmode.modeAt(ctx.io, ctx.arena, ctx.cwd, rr, st), .digits = 5 } };
        var c: Chmod = .{ .ctx = ctx, .spec = spec, .umask = fsmode.umask(), .recursive = recursive, .verbose = verbose, .changes = changes, .quiet = quiet };
        for (operands) |path| c.one(ctx, ctx.exe(path), path, true); // Windows: `prog` is `prog.exe` when that is all there is
        return c.status;
    }
    if (mode_text == null) {
        if (operands.len == 0) return ctx.usage("missing operand", .{});
        mode_text = operands[0];
        operands = operands[1..];
    }
    if (operands.len == 0) return ctx.usage("missing operand after '{s}'", .{mode_text.?});
    const spec = fsmode.parse(ctx.arena, mode_text.?) catch |e| switch (e) {
        error.InvalidMode => return ctx.fail("invalid mode: '{s}'", .{mode_text.?}),
        else => |other| return other,
    };
    var c: Chmod = .{ .ctx = ctx, .spec = spec, .umask = fsmode.umask(), .recursive = recursive, .verbose = verbose, .changes = changes, .quiet = quiet };
    for (operands) |path| c.one(ctx, ctx.exe(path), path, true); // Windows: `prog` is `prog.exe` when that is all there is
    return c.status;
}

test "chmod's cases" {
    try @import("casetest.zig").run(@embedFile("testdata/chmod.cases"), &run);
}

const testing = std.testing;
const builtin = @import("builtin");
const fstest = @import("fstest.zig");

fn put(dir: Io.Dir, path: []const u8, mode: u32, is_dir: bool) !void {
    if (is_dir) try dir.createDirPath(testing.io, path) else try dir.writeFile(testing.io, .{ .sub_path = path, .data = "x" });
    try fsmode.setPermsAt(testing.io, dir, path, @intCast(mode));
}

test "a table of modes on files and directories" {
    if (builtin.os.tag == .windows) return error.SkipZigTest;
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const um = fsmode.umask();
    const rows = [_]struct { mode: []const u8, start: u32, is_dir: bool, want: u32 }{
        .{ .mode = "755", .start = 0o640, .is_dir = false, .want = 0o755 },
        .{ .mode = "4755", .start = 0o640, .is_dir = false, .want = 0o4755 },
        .{ .mode = "755", .start = 0o6750, .is_dir = true, .want = 0o6755 },
        .{ .mode = "00755", .start = 0o6750, .is_dir = true, .want = 0o755 },
        .{ .mode = "u+x", .start = 0o640, .is_dir = false, .want = 0o740 },
        .{ .mode = "u=rwx,g=rx,o=", .start = 0o640, .is_dir = false, .want = 0o750 },
        .{ .mode = "g=u", .start = 0o640, .is_dir = false, .want = 0o660 },
        .{ .mode = "a-w", .start = 0o666, .is_dir = false, .want = 0o444 },
        .{ .mode = "go-rwx", .start = 0o777, .is_dir = true, .want = 0o700 },
        .{ .mode = "u+s,g+s", .start = 0o755, .is_dir = false, .want = 0o6755 },
        .{ .mode = "g-s", .start = 0o6755, .is_dir = true, .want = 0o4755 },
        .{ .mode = "u=rwx", .start = 0o6755, .is_dir = true, .want = 0o6755 },
        .{ .mode = "u=rwx", .start = 0o6755, .is_dir = false, .want = 0o2755 },
        .{ .mode = "+t", .start = 0o755, .is_dir = true, .want = 0o1755 },
        .{ .mode = "a+X", .start = 0o640, .is_dir = true, .want = 0o751 },
        .{ .mode = "a+X", .start = 0o640, .is_dir = false, .want = 0o640 },
        .{ .mode = "a+X", .start = 0o740, .is_dir = false, .want = 0o751 },
        .{ .mode = "+x", .start = 0o640, .is_dir = false, .want = 0o640 | (0o111 & ~um) },
        .{ .mode = "-w", .start = 0o777, .is_dir = false, .want = 0o777 & ~(0o222 & ~um) },
        .{ .mode = "0", .start = 0o777, .is_dir = false, .want = 0 },
    };
    for (rows, 0..) |row, i| {
        const name = try std.fmt.allocPrint(arena, "t{d}", .{i});
        try put(tmp.dir, name, row.start, row.is_dir);
        const r = try fstest.run(arena, tmp.dir, &run, "chmod", &.{ row.mode, name }, "");
        try testing.expectEqual(@as(u8, 0), r.status);
        testing.expectEqual(row.want, try fstest.modeAt(tmp.dir, name)) catch |e| {
            std.debug.print("chmod {s} from {o} dir={}\n", .{ row.mode, row.start, row.is_dir });
            return e;
        };
        try fsmode.setPermsAt(testing.io, tmp.dir, name, 0o755);
    }
}

test "-w and -x as modes, and -R -w" {
    if (builtin.os.tag == .windows) return error.SkipZigTest;
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const um = fsmode.umask();
    try put(tmp.dir, "f", 0o777, false);
    var r = try fstest.run(arena, tmp.dir, &run, "chmod", &.{ "-w", "f" }, "");
    try testing.expectEqual(@as(u8, 0), r.status);
    try testing.expectEqual(@as(u32, 0o777 & ~(0o222 & ~um)), try fstest.modeAt(tmp.dir, "f"));
    try put(tmp.dir, "g", 0o777, false);
    r = try fstest.run(arena, tmp.dir, &run, "chmod", &.{ "-R", "-x", "g" }, "");
    try testing.expectEqual(@as(u8, 0), r.status);
    try testing.expectEqual(@as(u32, 0o666), try fstest.modeAt(tmp.dir, "g"));
    // after -- the dash is a file name
    try put(tmp.dir, "-w", 0o600, false);
    r = try fstest.run(arena, tmp.dir, &run, "chmod", &.{ "644", "--", "-w" }, "");
    try testing.expectEqual(@as(u8, 0), r.status);
    try testing.expectEqual(@as(u32, 0o644), try fstest.modeAt(tmp.dir, "-w"));
}

test "-R: a tree, links in it, a directory that loses its access" {
    if (builtin.os.tag == .windows) return error.SkipZigTest;
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try put(tmp.dir, "t", 0o755, true);
    try put(tmp.dir, "t/a", 0o644, false);
    try put(tmp.dir, "t/s", 0o755, true);
    try put(tmp.dir, "t/s/b", 0o644, false);
    try put(tmp.dir, "outside", 0o644, false);
    // a failing test must not leave unreadable directories behind
    defer fsmode.setPermsAt(testing.io, tmp.dir, "t/s", 0o755) catch {};
    defer fsmode.setPermsAt(testing.io, tmp.dir, "t", 0o755) catch {};
    try tmp.dir.symLink(testing.io, "../outside", "t/l", .{});
    const r = try fstest.run(arena, tmp.dir, &run, "chmod", &.{ "-R", "go-rwx", "t" }, "");
    try testing.expectEqual(@as(u8, 0), r.status);
    try testing.expectEqual(@as(u32, 0o700), try fstest.modeAt(tmp.dir, "t"));
    try testing.expectEqual(@as(u32, 0o600), try fstest.modeAt(tmp.dir, "t/a"));
    try testing.expectEqual(@as(u32, 0o700), try fstest.modeAt(tmp.dir, "t/s"));
    try testing.expectEqual(@as(u32, 0o600), try fstest.modeAt(tmp.dir, "t/s/b"));
    // the link's referent is not touched
    try testing.expectEqual(@as(u32, 0o644), try fstest.modeAt(tmp.dir, "outside"));
    // a directory that loses its access cannot be entered afterwards: an
    // error (status 1), the directory itself is changed (as uutils does)
    const r2 = try fstest.run(arena, tmp.dir, &run, "chmod", &.{ "-R", "a-rwx", "t" }, "");
    // (the superuser enters it all the same)
    const root = if (fsmode.euid()) |e| e == 0 else false;
    try testing.expectEqual(@as(u8, if (root) 0 else 1), r2.status);
    try testing.expect(root or r2.err.len > 0);
    try testing.expectEqual(@as(u32, 0), try fstest.modeAt(tmp.dir, "t"));
    if (root) return;
    try fsmode.setPermsAt(testing.io, tmp.dir, "t", 0o755);
    try testing.expectEqual(@as(u32, 0o600), try fstest.modeAt(tmp.dir, "t/a"));
    try testing.expectEqual(@as(u32, 0o700), try fstest.modeAt(tmp.dir, "t/s"));
}

test "-v, -c and -f output" {
    if (builtin.os.tag == .windows) return error.SkipZigTest;
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try put(tmp.dir, "f", 0o640, false);
    try put(tmp.dir, "d", 0o750, true);
    try put(tmp.dir, "d/g", 0o644, false);
    try tmp.dir.symLink(testing.io, "f", "d/l", .{});
    var r = try fstest.run(arena, tmp.dir, &run, "chmod", &.{ "-v", "755", "f" }, "");
    try testing.expectEqualStrings("mode of 'f' changed from 0640 (rw-r-----) to 0755 (rwxr-xr-x)\n", r.out);
    r = try fstest.run(arena, tmp.dir, &run, "chmod", &.{ "-v", "755", "f" }, "");
    try testing.expectEqualStrings("mode of 'f' retained as 0755 (rwxr-xr-x)\n", r.out);
    r = try fstest.run(arena, tmp.dir, &run, "chmod", &.{ "-c", "755", "f" }, "");
    try testing.expectEqualStrings("", r.out);
    r = try fstest.run(arena, tmp.dir, &run, "chmod", &.{ "-c", "4700", "f" }, "");
    try testing.expectEqualStrings("mode of 'f' changed from 0755 (rwxr-xr-x) to 4700 (rws------)\n", r.out);
    r = try fstest.run(arena, tmp.dir, &run, "chmod", &.{ "-Rv", "go-rwx", "d" }, "");
    try testing.expectEqualStrings("mode of 'd' changed from 0750 (rwxr-x---) to 0700 (rwx------)\n" ++
        "mode of 'd/g' changed from 0644 (rw-r--r--) to 0600 (rw-------)\n" ++
        "neither symbolic link 'd/l' nor referent has been changed\n", r.out);
    r = try fstest.run(arena, tmp.dir, &run, "chmod", &.{ "-f", "755", "nosuch" }, "");
    try testing.expectEqual(@as(u8, 1), r.status);
    try testing.expectEqualStrings("", r.err);
    r = try fstest.run(arena, tmp.dir, &run, "chmod", &.{ "755", "nosuch" }, "");
    try testing.expectEqual(@as(u8, 1), r.status);
    try testing.expect(r.err.len > 0);
    // a link on the command line changes what it points to
    try tmp.dir.symLink(testing.io, "f", "cl", .{});
    r = try fstest.run(arena, tmp.dir, &run, "chmod", &.{ "600", "cl" }, "");
    try testing.expectEqual(@as(u32, 0o600), try fstest.modeAt(tmp.dir, "f"));
    // a dangling one is an error
    try tmp.dir.symLink(testing.io, "nowhere", "dang", .{});
    r = try fstest.run(arena, tmp.dir, &run, "chmod", &.{ "600", "dang" }, "");
    try testing.expectEqual(@as(u8, 1), r.status);
}

test "Windows: chmod sets and clears the read-only attribute; -v shows 0444 and 0666; directories are left alone" {
    if (builtin.os.tag != .windows) return error.SkipZigTest;
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try put(tmp.dir, "f", 0o644, false);
    try put(tmp.dir, "d", 0o755, true);
    try put(tmp.dir, "d/g", 0o644, false);
    const io = testing.io;
    var r = try fstest.run(arena, tmp.dir, &run, "chmod", &.{ "-v", "640", "f" }, "");
    try testing.expectEqualStrings("mode of 'f' retained as 0666 (rw-rw-rw-)\n", r.out);
    r = try fstest.run(arena, tmp.dir, &run, "chmod", &.{ "-v", "444", "f" }, "");
    try testing.expectEqualStrings("mode of 'f' changed from 0666 (rw-rw-rw-) to 0444 (r--r--r--)\n", r.out);
    try testing.expect(try fsmode.winAttrs(io, arena, tmp.dir, "f") & 1 != 0);
    // a read-only file: the mode reads as 0444; u+w clears the attribute
    r = try fstest.run(arena, tmp.dir, &run, "chmod", &.{ "-c", "u+w", "f" }, "");
    try testing.expectEqualStrings("mode of 'f' changed from 0444 (r--r--r--) to 0666 (rw-rw-rw-)\n", r.out);
    try testing.expect(try fsmode.winAttrs(io, arena, tmp.dir, "f") & 1 == 0);
    // a mode that takes the write bit away from the owner, with both separators in the name
    r = try fstest.run(arena, tmp.dir, &run, "chmod", &.{ "a-w", "d\\g" }, "");
    try testing.expectEqual(@as(u8, 0), r.status);
    try testing.expect(try fsmode.winAttrs(io, arena, tmp.dir, "d/g") & 1 != 0);
    // a directory is left alone, and its files are changed by -R
    r = try fstest.run(arena, tmp.dir, &run, "chmod", &.{ "-Rv", "a+w", "d" }, "");
    try testing.expectEqualStrings("mode of 'd' retained as 0777 (rwxrwxrwx)\nmode of 'd/g' changed from 0444 (r--r--r--) to 0666 (rw-rw-rw-)\n", r.out);
    // a missing file and a bad mode
    r = try fstest.run(arena, tmp.dir, &run, "chmod", &.{ "644", "nosuch" }, "");
    try testing.expectEqual(@as(u8, 1), r.status);
    r = try fstest.run(arena, tmp.dir, &run, "chmod", &.{ "-v", "644", "" }, "");
    try testing.expectEqual(@as(u8, 1), r.status);
    r = try fstest.run(arena, tmp.dir, &run, "chmod", &.{ "9z", "f" }, "");
    try testing.expectEqual(@as(u8, 1), r.status);
}
