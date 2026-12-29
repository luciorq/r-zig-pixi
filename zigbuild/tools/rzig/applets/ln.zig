//! ln: make links (POSIX.1-2024 ln). `ln TARGET LINK`, `ln TARGET...
//! DIR`, `ln -t DIR TARGET...`, `ln -T TARGET LINK`, `ln TARGET` (a link in
//! the current directory named like the target's last part).
//!
//! Options: -s (symbolic links; the default is hard links), -f (remove an
//! existing destination; a directory is never removed), -n (a destination
//! that is a symbolic link to a directory is a file, not a directory to
//! link into), -r (with -s: the link's text is the target's path relative
//! to the link's directory, both taken as real paths), -v (prints `'link'
//! -> 'target'` for a symbolic link and `'link' => 'target'` for a hard
//! one), -i (accepted, never asks), -L (a hard link follows a symbolic
//! link target), -P (it does not: the default), -t DIR, -T; long forms
//! --symbolic --force --no-dereference --relative --verbose --interactive
//! --logical --physical --target-directory=DIR --no-target-directory.
//! Any other option (-b, -S, -d, -F, ...) is exit status 2.
//!
//! Hard links of a directory are refused (status 1). On Windows a hard link
//! is made with CreateHardLinkW (NTFS only: fsmode.hardLink); a symbolic
//! link needs the OS privilege (developer mode or an administrator) and the
//! error is shown when it is missing. Status 1 when any link could not be made, the rest still
//! being tried; no operand is status 2.
//!
//! Windows, MSYS2's `.exe` rule (fsmode.exeFile, one function for every applet): a hard link to `prog` is
//!   made to `prog.exe` when nothing is called `prog`, and the link to a real program gets `.exe` in its
//!   name (`ln prog l` makes `l.exe`; symbolic links are not changed). Linux and macOS: `prog` is never
//!   `prog.exe`.
const std = @import("std");
const builtin = @import("builtin");
const applet = @import("applet.zig");
const opts = @import("opts.zig");
const fsmode = @import("fsmode.zig");

const longs = [_]opts.Long{
    .{ .name = "symbolic", .short = 's' },
    .{ .name = "force", .short = 'f' },
    .{ .name = "no-dereference", .short = 'n' },
    .{ .name = "relative", .short = 'r' },
    .{ .name = "verbose", .short = 'v' },
    .{ .name = "interactive", .short = 'i' },
    .{ .name = "logical", .short = 'L' },
    .{ .name = "physical", .short = 'P' },
    .{ .name = "target-directory", .arg = true, .short = 't' },
    .{ .name = "no-target-directory", .short = 'T' },
};

const Linker = struct {
    ctx: *applet.Ctx,
    symbolic: bool = false,
    force: bool = false,
    relative: bool = false,
    verbose: bool = false,
    logical: bool = false,
    status: u8 = 0,

    fn bad(l: *Linker, comptime fmt: []const u8, args: anytype) void {
        l.ctx.warn(fmt, args);
        l.status = 1;
    }

    fn real(l: *Linker, path: []const u8) ?[]const u8 {
        return l.ctx.cwd.realPathFileAlloc(l.ctx.io, path, l.ctx.arena) catch null;
    }

    /// `path` made absolute with every link in the part that exists
    /// resolved; names that do not exist are kept as written (`.` dropped,
    /// `..` taken off the one before), as `realpath -m` does.
    fn realMissing(l: *Linker, path: []const u8) ![]const u8 {
        const ctx = l.ctx;
        if (l.real(path)) |p| return p;
        var tail: std.ArrayList([]const u8) = .empty; // names still to put on, last first
        var cur: []const u8 = path;
        var up: usize = 0; // `..` seen while popping: they cancel the next names
        while (true) {
            if (l.real(cur)) |p| {
                var out = p;
                var i = tail.items.len;
                while (i > 0) {
                    i -= 1;
                    out = try std.fs.path.join(ctx.arena, &.{ out, tail.items[i] });
                }
                return out;
            }
            const trimmed = std.mem.trimEnd(u8, cur, "/\\");
            const name = std.fs.path.basename(trimmed);
            if (name.len == 0 or trimmed.len == 0) return error.FileNotFound;
            if (std.mem.eql(u8, name, ".")) {
                // nothing
            } else if (std.mem.eql(u8, name, "..")) {
                up += 1;
            } else if (up > 0) {
                up -= 1;
            } else {
                try tail.append(ctx.arena, name);
            }
            cur = std.fs.path.dirname(trimmed) orelse ".";
            if (std.mem.eql(u8, cur, trimmed)) return error.FileNotFound;
        }
    }

    /// The text of a relative symbolic link from `link` to `target`.
    fn relativeTarget(l: *Linker, target: []const u8, link: []const u8) ![]const u8 {
        const ctx = l.ctx;
        const link_dir_in = std.fs.path.dirname(link) orelse ".";
        const link_dir = l.real(link_dir_in) orelse return error.FileNotFound;
        const target_abs = try l.realMissing(target);
        const rel = try std.fs.path.relative(ctx.arena, link_dir, ctx.env, link_dir, target_abs);
        return if (rel.len == 0) "." else rel;
    }

    fn make(l: *Linker, target_given: []const u8, link_given: []const u8) void {
        const ctx = l.ctx;
        const kind: []const u8 = if (l.symbolic) "symbolic" else "hard";
        // Windows (fsmode.exeFile): `ln prog x` links `prog.exe` when that is all there is; the link
        // to a program (a file the system can load) is a program: its name gets `.exe`, as under MSYS2
        const target = if (l.symbolic) target_given else ctx.exe(target_given);
        const link = if (l.symbolic) link_given else fsmode.programName(ctx.io, ctx.arena, ctx.cwd, target, link_given);
        if (!l.symbolic) {
            const tst = ctx.cwd.statFile(ctx.io, target, .{ .follow_symlinks = l.logical }) catch |e| {
                l.bad("failed to access '{s}': {s}", .{ target, applet.errText(e) });
                return;
            };
            if (tst.kind == .directory) {
                l.bad("{s}: hard link not allowed for directory", .{target});
                return;
            }
        }
        if (ctx.cwd.statFile(ctx.io, link, .{ .follow_symlinks = false })) |lst| {
            if (!l.force) {
                l.bad("failed to create {s} link '{s}': File exists", .{ kind, link });
                return;
            }
            if (lst.kind == .directory) {
                l.bad("cannot remove '{s}': Is a directory", .{link});
                return;
            }
            // removing the destination must not remove the target itself
            if (ctx.cwd.statFile(ctx.io, target, .{ .follow_symlinks = l.symbolic or l.logical })) |tst| {
                if (tst.inode == lst.inode and tst.kind == lst.kind) {
                    l.bad("'{s}' and '{s}' are the same file", .{ target, link });
                    return;
                }
            } else |_| {}
            ctx.cwd.deleteFile(ctx.io, link) catch |e| {
                l.bad("cannot remove '{s}': {s}", .{ link, applet.errText(e) });
                return;
            };
        } else |_| {}
        if (l.symbolic) {
            const text = if (l.relative) l.relativeTarget(target, link) catch |e| {
                l.bad("failed to create symbolic link '{s}': {s}", .{ link, applet.errText(e) });
                return;
            } else target;
            // an empty link text is an error everywhere (macOS would make it)
            if (text.len == 0) {
                l.bad("failed to create symbolic link '{s}': {s}", .{ link, applet.errText(error.FileNotFound) });
                return;
            }
            var is_dir = false;
            if (builtin.os.tag == .windows) {
                const base = std.fs.path.dirname(link) orelse ".";
                const full = if (std.fs.path.isAbsolute(text)) text else (std.fs.path.join(ctx.arena, &.{ base, text }) catch text);
                if (ctx.cwd.statFile(ctx.io, full, .{})) |s| is_dir = s.kind == .directory else |_| {}
            }
            ctx.cwd.symLink(ctx.io, text, link, .{ .is_directory = is_dir }) catch |e| {
                l.bad("failed to create symbolic link '{s}': {s}", .{ link, applet.errText(if (e == error.BadPathName) error.FileNotFound else e) });
                return;
            };
            if (l.verbose) ctx.out.print("'{s}' -> '{s}'\n", .{ link, text }) catch {};
        } else {
            fsmode.hardLink(ctx, target, link, l.logical) catch |e| {
                l.bad("failed to create hard link '{s}' => '{s}': {s}", .{ link, target, applet.errText(if (e == error.BadPathName) error.FileNotFound else e) });
                return;
            };
            if (l.verbose) ctx.out.print("'{s}' => '{s}'\n", .{ link, target }) catch {};
        }
    }
};

fn isDirectory(ctx: *applet.Ctx, path: []const u8, follow: bool) bool {
    const st = ctx.cwd.statFile(ctx.io, path, .{ .follow_symlinks = follow }) catch return false;
    return st.kind == .directory;
}

pub fn run(ctx: *applet.Ctx, args: []const []const u8) anyerror!u8 {
    var p: opts.Parser = .{ .args = args, .shorts = "sfnrviLPt:T", .longs = &longs, .permute = true };
    var l: Linker = .{ .ctx = ctx };
    var no_deref = false;
    var target_dir: ?[]const u8 = null;
    var no_target = false;
    while (p.next(ctx.arena) catch |e| return p.report(ctx, e)) |o| switch (o.short) {
        's' => l.symbolic = true,
        'f' => l.force = true,
        'n' => no_deref = true,
        'r' => l.relative = true,
        'v' => l.verbose = true,
        'i' => {},
        'L' => l.logical = true,
        'P' => l.logical = false,
        't' => target_dir = o.arg.?,
        'T' => no_target = true,
        else => unreachable,
    };
    const operands = p.rest();
    if (l.relative and !l.symbolic) return ctx.usage("-r needs -s", .{});
    if (target_dir != null and no_target) return ctx.usage("cannot combine --target-directory and --no-target-directory", .{});
    if (operands.len == 0) return ctx.usage("missing file operand", .{});

    // the directory to link into, if any
    var into: ?[]const u8 = null;
    if (target_dir) |t| {
        if (!isDirectory(ctx, t, true)) return ctx.fail("target '{s}' is not a directory", .{t});
        into = t;
    } else if (!no_target) {
        if (operands.len == 1) {
            into = ".";
        } else {
            const last = operands[operands.len - 1];
            if (isDirectory(ctx, last, !no_deref)) into = last;
        }
    }
    if (into) |dir| {
        const targets = if (target_dir != null or operands.len == 1) operands else operands[0 .. operands.len - 1];
        for (targets) |t| {
            const base = std.fs.path.basename(t);
            if (base.len == 0) {
                l.bad("cannot link '{s}' into '{s}'", .{ t, dir });
                continue;
            }
            const link = fsmode.joinPath(ctx.arena, dir, base) catch |e| return ctx.fail("{s}", .{applet.errText(e)});
            // `ln TARGET` of a name in the current directory would make it a link to itself
            l.make(t, if (std.mem.eql(u8, dir, ".")) base else link);
        }
        return l.status;
    }
    if (operands.len == 2) {
        l.make(operands[0], operands[1]);
        return l.status;
    }
    if (operands.len == 1) return ctx.usage("missing destination file operand after '{s}'", .{operands[0]});
    if (no_target) return ctx.usage("extra operand '{s}'", .{operands[2]});
    ctx.warn("target '{s}' is not a directory", .{operands[operands.len - 1]});
    return 1;
}

test "ln's cases" {
    try @import("casetest.zig").run(@embedFile("testdata/ln.cases"), &run);
}

const testing = std.testing;
const fstest = @import("fstest.zig");

fn linkText(dir: std.Io.Dir, path: []const u8, buf: []u8) ![]const u8 {
    const n = try dir.readLink(testing.io, path, buf);
    return buf[0..n];
}

test "hard links share the inode; symbolic links hold the text given" {
    if (builtin.os.tag == .windows) return error.SkipZigTest;
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const d = tmp.dir;
    try d.writeFile(testing.io, .{ .sub_path = "a", .data = "A" });
    var r = try fstest.run(arena, d, &run, "ln", &.{ "a", "h" }, "");
    try testing.expectEqual(@as(u8, 0), r.status);
    const sa = try d.statFile(testing.io, "a", .{});
    const sh = try d.statFile(testing.io, "h", .{});
    try testing.expectEqual(sa.inode, sh.inode);
    try testing.expectEqual(@as(std.Io.File.NLink, 2), sa.nlink);
    var buf: [64]u8 = undefined;
    r = try fstest.run(arena, d, &run, "ln", &.{ "-s", "a", "s" }, "");
    try testing.expectEqualStrings("a", try linkText(d, "s", &buf));
    r = try fstest.run(arena, d, &run, "ln", &.{ "-s", "../not/here", "dang" }, "");
    try testing.expectEqualStrings("../not/here", try linkText(d, "dang", &buf));
    // -f replaces
    r = try fstest.run(arena, d, &run, "ln", &.{ "-sf", "b", "s" }, "");
    try testing.expectEqualStrings("b", try linkText(d, "s", &buf));
    // a hard link of a symbolic link is a link to the link (-P), or to its target (-L)
    r = try fstest.run(arena, d, &run, "ln", &.{ "s", "hl" }, "");
    try testing.expectEqualStrings("b", try linkText(d, "hl", &buf));
    try d.symLink(testing.io, "a", "toa", .{});
    r = try fstest.run(arena, d, &run, "ln", &.{ "-L", "toa", "followed" }, "");
    try testing.expectEqual(@as(u8, 0), r.status);
    try testing.expectError(error.NotLink, d.readLink(testing.io, "followed", &buf));
    try testing.expectEqual(sa.inode, (try d.statFile(testing.io, "followed", .{})).inode);
    // into a directory: the link is named like the target's last part
    try d.createDirPath(testing.io, "dir");
    r = try fstest.run(arena, d, &run, "ln", &.{ "-s", "x/y/target", "dir" }, "");
    try testing.expectEqualStrings("x/y/target", try linkText(d, "dir/target", &buf));
}

test "-r: the text is the path from the link's directory" {
    if (builtin.os.tag == .windows) return error.SkipZigTest;
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const d = tmp.dir;
    try d.createDirPath(testing.io, "x/y/z");
    try d.createDirPath(testing.io, "d");
    try d.writeFile(testing.io, .{ .sub_path = "a", .data = "A" });
    var buf: [128]u8 = undefined;
    const rows = [_]struct { args: []const []const u8, link: []const u8, want: []const u8 }{
        .{ .args = &.{ "-sr", "a", "d/rel" }, .link = "d/rel", .want = "../a" },
        .{ .args = &.{ "-sr", "a", "samedir" }, .link = "samedir", .want = "a" },
        .{ .args = &.{ "-sr", "a", "x/y/z/l" }, .link = "x/y/z/l", .want = "../../../a" },
        .{ .args = &.{ "-sr", "x/y", "x/lnk" }, .link = "x/lnk", .want = "y" },
        .{ .args = &.{ "-sr", "x", "x2" }, .link = "x2", .want = "x" },
        .{ .args = &.{ "-sr", "x/y/z", "x/y/zz" }, .link = "x/y/zz", .want = "z" },
        .{ .args = &.{ "-sr", ".", "dot" }, .link = "dot", .want = "." },
        .{ .args = &.{ "-sr", "nothere", "missing" }, .link = "missing", .want = "nothere" },
        .{ .args = &.{ "-sr", "a", "d/" }, .link = "d/a", .want = "../a" },
    };
    for (rows) |row| {
        const r = try fstest.run(arena, d, &run, "ln", row.args, "");
        try testing.expectEqual(@as(u8, 0), r.status);
        testing.expectEqualStrings(row.want, try linkText(d, row.link, &buf)) catch |e| {
            std.debug.print("ln {s} {s}\n", .{ row.args[1], row.args[2] });
            return e;
        };
    }
    // an absolute target is made relative too
    const abs = try d.realPathFileAlloc(testing.io, "a", arena);
    const r = try fstest.run(arena, d, &run, "ln", &.{ "-sr", abs, "d/abs" }, "");
    try testing.expectEqual(@as(u8, 0), r.status);
    try testing.expectEqualStrings("../a", try linkText(d, "d/abs", &buf));
}
