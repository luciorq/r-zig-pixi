//! cp: copy files and directory trees (POSIX.1-2024 cp, GNU's usual
//! options). `cp SRC DST`, `cp SRC... DIR`, `cp -t DIR SRC...`,
//! `cp -T SRC DST`. The work is fscopy.zig's.
//!
//! Options: -R -r (recursive), -p (mode and times), -f (remove a
//! destination that cannot be opened), -i (accepted; never asks: there is
//! no terminal), -P (do not follow symbolic links), -L (follow all), -H
//! (follow those on the command line), -a (-R -P and keep mode, times and
//! hard links), -d (-P and keep hard links), -n (do not overwrite), -u
//! (only when the source is newer), -v (print `'src' -> 'dst'`), -t DIR,
//! -T; long forms --recursive --force --interactive --no-dereference
//! --dereference --archive --no-clobber --update --verbose
//! --target-directory=DIR --no-target-directory. Without -P, -L or -H a
//! recursive copy follows no symbolic links and a plain copy follows all.
//! --preserve[=LIST] (LIST: mode, timestamps, links, ownership, context,
//! xattr, all; ownership, context and xattr are accepted and do nothing:
//! std cannot set them, and cp as an ordinary user cannot either) and
//! --reflink[=auto|never] (a plain copy; `always` is exit 2). Any other
//! option (-s, -l, -b, -S, -x, -Z, --sparse, ...) is exit status 2.
//! Ownership is not preserved (-p and -a keep mode and times). Without -R a
//! device, fifo or socket is read like a file (`cp /dev/null f` empties
//! f); with -R it is an error: std has no mkfifo or mknod. Windows: a mode is the
//! read-only attribute, a directory's times are not set, and a symbolic link
//! is copied as one only where the OS lets the user make them.
//!
//! Windows, MSYS2's `.exe` rule (fsmode.exeFile, one function for every applet): a source `prog` that
//!   names nothing is `prog.exe` when that is a file, and then the copy is `NAME.exe` too (`cp prog d/`
//!   makes `d/prog.exe`, `cp prog.exe x` makes `x`); a destination that names nothing while `NAME.exe` is
//!   a file is that file. Linux and macOS: `prog` is never `prog.exe`.
const std = @import("std");
const applet = @import("applet.zig");
const opts = @import("opts.zig");
const fscopy = @import("fscopy.zig");

const longs = [_]opts.Long{
    .{ .name = "recursive", .short = 'R' },
    .{ .name = "force", .short = 'f' },
    .{ .name = "interactive", .short = 'i' },
    .{ .name = "no-dereference", .short = 'P' },
    .{ .name = "dereference", .short = 'L' },
    .{ .name = "archive", .short = 'a' },
    .{ .name = "no-clobber", .short = 'n' },
    .{ .name = "update", .short = 'u' },
    .{ .name = "verbose", .short = 'v' },
    .{ .name = "target-directory", .arg = true, .short = 't' },
    .{ .name = "no-target-directory", .short = 'T' },
};

/// `--preserve[=LIST]` and `--reflink[=WHEN]` take an optional value,
/// which opts.Parser has no form for: they are taken out of the argument
/// list before it runs. Null after a message (the status is then 2).
fn takeLongs(ctx: *applet.Ctx, args: []const []const u8, o: *fscopy.Options, rest: *std.ArrayList([]const u8)) bool {
    var ended = false;
    for (args) |a| {
        if (ended or !std.mem.startsWith(u8, a, "--")) {
            rest.append(ctx.arena, a) catch return false;
            continue;
        }
        if (a.len == 2) {
            ended = true;
            rest.append(ctx.arena, a) catch return false;
            continue;
        }
        const eq = std.mem.indexOfScalar(u8, a, '=');
        const name = a[2 .. eq orelse a.len];
        const value: ?[]const u8 = if (eq) |e| a[e + 1 ..] else null;
        if (name.len >= 3 and std.mem.startsWith(u8, "preserve", name)) {
            const list = value orelse "mode,ownership,timestamps";
            var it = std.mem.splitScalar(u8, list, ',');
            while (it.next()) |item| {
                if (std.mem.eql(u8, item, "mode")) {
                    o.preserve_mode = true;
                } else if (std.mem.eql(u8, item, "timestamps")) {
                    o.preserve_times = true;
                } else if (std.mem.eql(u8, item, "links")) {
                    o.preserve_links = true;
                } else if (std.mem.eql(u8, item, "all")) {
                    o.preserve_mode = true;
                    o.preserve_times = true;
                    o.preserve_links = true;
                } else if (!(std.mem.eql(u8, item, "ownership") or std.mem.eql(u8, item, "context") or std.mem.eql(u8, item, "xattr"))) {
                    ctx.warn("invalid argument '{s}' for '--preserve'", .{item});
                    return false;
                }
            }
        } else if (name.len >= 3 and std.mem.startsWith(u8, "reflink", name)) {
            if (value) |v| if (!(std.mem.eql(u8, v, "auto") or std.mem.eql(u8, v, "never"))) {
                ctx.warn("--reflink={s} is not supported: files are always copied", .{v});
                return false;
            };
        } else rest.append(ctx.arena, a) catch return false;
    }
    return true;
}

pub fn run(ctx: *applet.Ctx, args: []const []const u8) anyerror!u8 {
    var o: fscopy.Options = .{};
    var kept: std.ArrayList([]const u8) = .empty;
    if (!takeLongs(ctx, args, &o, &kept)) return 2;
    var p: opts.Parser = .{ .args = kept.items, .shorts = "RrpfiPLHandnuvt:T", .longs = &longs, .permute = true };
    var deref: ?fscopy.Deref = null;
    var target: ?[]const u8 = null;
    var no_target = false;
    while (p.next(ctx.arena) catch |e| return p.report(ctx, e)) |opt| switch (opt.short) {
        'R', 'r' => o.recursive = true,
        'p' => {
            o.preserve_mode = true;
            o.preserve_times = true;
        },
        'f' => o.force = true,
        'i' => {},
        'P' => deref = .never,
        'L' => deref = .always,
        'H' => deref = .cmdline,
        'a' => {
            o.recursive = true;
            deref = .never;
            o.preserve_mode = true;
            o.preserve_times = true;
            o.preserve_links = true;
        },
        'd' => {
            deref = .never;
            o.preserve_links = true;
        },
        'n' => o.no_clobber = true,
        'u' => o.update = true,
        'v' => o.verbose = true,
        't' => target = opt.arg.?,
        'T' => no_target = true,
        else => unreachable,
    };
    const operands = p.rest();
    o.deref = deref orelse if (o.recursive) .never else .always;
    if (target != null and no_target) return ctx.usage("cannot combine --target-directory and --no-target-directory", .{});

    var c = fscopy.Copier.init(ctx, o);
    if (target) |dir| {
        if (operands.len == 0) return ctx.usage("missing file operand", .{});
        return copyInto(&c, operands, dir);
    }
    switch (operands.len) {
        0 => return ctx.usage("missing file operand", .{}),
        1 => return ctx.usage("missing destination file operand after '{s}'", .{operands[0]}),
        else => {},
    }
    if (no_target) {
        if (operands.len != 2) return ctx.usage("extra operand '{s}'", .{operands[2]});
        c.copy(operands[0], operands[1], 0);
        return c.status;
    }
    const dst = operands[operands.len - 1];
    const sources = operands[0 .. operands.len - 1];
    if (isDir(ctx, dst)) return copyInto(&c, sources, dst);
    if (sources.len > 1) {
        ctx.warn("target '{s}' is not a directory", .{dst});
        return 1;
    }
    // `cp file name/` where name is not a directory
    if (dst.len > 0 and std.fs.path.isSep(dst[dst.len - 1]) and !isDirSource(ctx, sources[0], o)) {
        ctx.warn("cannot create regular file '{s}': Not a directory", .{dst});
        return 1;
    }
    c.copy(sources[0], dst, 0);
    return c.status;
}

fn isDir(ctx: *applet.Ctx, path: []const u8) bool {
    const st = ctx.cwd.statFile(ctx.io, path, .{}) catch return false;
    return st.kind == .directory;
}

/// Whether the source would be copied as a directory (so that `dst/` may
/// name a directory still to be made).
fn isDirSource(ctx: *applet.Ctx, src: []const u8, o: fscopy.Options) bool {
    if (!o.recursive) return false;
    const st = ctx.cwd.statFile(ctx.io, src, .{ .follow_symlinks = o.deref != .never }) catch return false;
    return st.kind == .directory;
}

fn copyInto(c: *fscopy.Copier, sources: []const []const u8, dir: []const u8) u8 {
    const ctx = c.ctx;
    if (!isDir(ctx, dir)) {
        ctx.warn("target '{s}' is not a directory", .{dir});
        return 1;
    }
    for (sources) |s| {
        const base = std.fs.path.basename(s);
        if (base.len == 0) {
            ctx.warn("cannot copy '{s}' into '{s}'", .{ s, dir });
            c.status = 1;
            continue;
        }
        const d = fsmode.joinPath(ctx.arena, dir, base) catch |e| {
            ctx.warn("{s}", .{applet.errText(e)});
            return 1;
        };
        c.copy(s, d, 0);
    }
    return c.status;
}

test "cp's cases" {
    try @import("casetest.zig").run(@embedFile("testdata/cp.cases"), &run);
}

const testing = std.testing;
const builtin = @import("builtin");
const Io = std.Io;
const fsmode = @import("fsmode.zig");
const fstest = @import("fstest.zig");

test "modes and times: new files get the source mode less the umask, -p exactly, existing ones keep theirs" {
    if (builtin.os.tag == .windows) return error.SkipZigTest;
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const d = tmp.dir;
    const um = fsmode.umask();
    try d.writeFile(testing.io, .{ .sub_path = "a", .data = "A" });
    try fsmode.setPermsAt(testing.io, d, "a", 0o751);
    try d.setTimestamps(testing.io, "a", .{ .access_timestamp = .{ .new = .{ .nanoseconds = 5_000_000_000 } }, .modify_timestamp = .{ .new = .{ .nanoseconds = 7_000_000_000 } } });
    var r = try fstest.run(arena, d, &run, "cp", &.{ "a", "b" }, "");
    try testing.expectEqual(@as(u8, 0), r.status);
    try testing.expectEqual(@as(u32, 0o751 & ~um), try fstest.modeAt(d, "b"));
    // not the source's times
    try testing.expect((try d.statFile(testing.io, "b", .{})).mtime.nanoseconds != 7_000_000_000);
    // reading a may have moved its access time (relatime): set them again
    try d.setTimestamps(testing.io, "a", .{ .access_timestamp = .{ .new = .{ .nanoseconds = 5_000_000_000 } }, .modify_timestamp = .{ .new = .{ .nanoseconds = 7_000_000_000 } } });
    r = try fstest.run(arena, d, &run, "cp", &.{ "-p", "a", "c" }, "");
    try testing.expectEqual(@as(u32, 0o751), try fstest.modeAt(d, "c"));
    const st = try d.statFile(testing.io, "c", .{});
    try testing.expectEqual(@as(i96, 7_000_000_000), st.mtime.nanoseconds);
    try testing.expectEqual(@as(i96, 5_000_000_000), st.atime.?.nanoseconds);
    // an existing destination keeps its mode, and its inode
    try d.writeFile(testing.io, .{ .sub_path = "e", .data = "old" });
    try fsmode.setPermsAt(testing.io, d, "e", 0o600);
    const before = (try d.statFile(testing.io, "e", .{})).inode;
    r = try fstest.run(arena, d, &run, "cp", &.{ "a", "e" }, "");
    try testing.expectEqual(@as(u32, 0o600), try fstest.modeAt(d, "e"));
    try testing.expectEqual(before, (try d.statFile(testing.io, "e", .{})).inode);
    try testing.expectEqualStrings("A", try d.readFileAlloc(testing.io, "e", arena, .unlimited));
    // set-user-ID: dropped without -p, kept with it
    try fsmode.setPermsAt(testing.io, d, "a", 0o4755);
    r = try fstest.run(arena, d, &run, "cp", &.{ "a", "s1" }, "");
    try testing.expectEqual(@as(u32, 0o755 & ~um), try fstest.modeAt(d, "s1"));
    r = try fstest.run(arena, d, &run, "cp", &.{ "-p", "a", "s2" }, "");
    try testing.expectEqual(@as(u32, 0o4755), try fstest.modeAt(d, "s2"));
}

test "-a: a tree with links, hard links and a read-only directory; -f onto a read-only file" {
    if (builtin.os.tag == .windows) return error.SkipZigTest;
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const d = tmp.dir;
    try d.createDirPath(testing.io, "src/ro");
    try d.writeFile(testing.io, .{ .sub_path = "src/f", .data = "F" });
    try d.writeFile(testing.io, .{ .sub_path = "src/ro/g", .data = "G" });
    try d.hardLink("src/f", d, "src/ro/h", testing.io, .{});
    try d.symLink(testing.io, "f", "src/sl", .{});
    try d.symLink(testing.io, "nowhere", "src/dang", .{});
    try fsmode.setPermsAt(testing.io, d, "src/ro", 0o555);
    defer fsmode.setPermsAt(testing.io, d, "src/ro", 0o755) catch {};
    defer fsmode.setPermsAt(testing.io, d, "dst/ro", 0o755) catch {};
    var r = try fstest.run(arena, d, &run, "cp", &.{ "-a", "src", "dst" }, "");
    try testing.expectEqual(@as(u8, 0), r.status);
    try testing.expectEqual(@as(u32, 0o555), try fstest.modeAt(d, "dst/ro"));
    var buf: [32]u8 = undefined;
    var n = try d.readLink(testing.io, "dst/sl", &buf);
    try testing.expectEqualStrings("f", buf[0..n]);
    n = try d.readLink(testing.io, "dst/dang", &buf);
    try testing.expectEqualStrings("nowhere", buf[0..n]);
    const sf = try d.statFile(testing.io, "dst/f", .{});
    const sh = try d.statFile(testing.io, "dst/ro/h", .{});
    try testing.expectEqual(sf.inode, sh.inode);
    try testing.expectEqual(@as(Io.File.NLink, 2), sf.nlink);
    // without -a the hard link is a second copy, and the read-only mode is kept
    r = try fstest.run(arena, d, &run, "cp", &.{ "-R", "src", "dst2" }, "");
    try testing.expectEqual(@as(u8, 0), r.status);
    try testing.expectEqual(@as(Io.File.NLink, 1), (try d.statFile(testing.io, "dst2/f", .{})).nlink);
    fsmode.setPermsAt(testing.io, d, "dst2/ro", 0o755) catch {};
    // -f
    try d.writeFile(testing.io, .{ .sub_path = "new", .data = "N" });
    try d.writeFile(testing.io, .{ .sub_path = "ro", .data = "R" });
    try fsmode.setPermsAt(testing.io, d, "ro", 0o444);
    r = try fstest.run(arena, d, &run, "cp", &.{ "-f", "new", "ro" }, "");
    try testing.expectEqual(@as(u8, 0), r.status);
    try testing.expectEqualStrings("N", try d.readFileAlloc(testing.io, "ro", arena, .unlimited));
}

test "-L and -H follow, -P does not; -u only takes a newer source" {
    if (builtin.os.tag == .windows) return error.SkipZigTest;
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const d = tmp.dir;
    try d.writeFile(testing.io, .{ .sub_path = "f", .data = "F" });
    try d.symLink(testing.io, "f", "sl", .{});
    var buf: [8]u8 = undefined;
    var r = try fstest.run(arena, d, &run, "cp", &.{ "-P", "sl", "p" }, "");
    try testing.expectEqual(@as(u8, 0), r.status);
    _ = try d.readLink(testing.io, "p", &buf);
    r = try fstest.run(arena, d, &run, "cp", &.{ "-L", "sl", "l" }, "");
    try testing.expectError(error.NotLink, d.readLink(testing.io, "l", &buf));
    r = try fstest.run(arena, d, &run, "cp", &.{ "-R", "sl", "r" }, "");
    _ = try d.readLink(testing.io, "r", &buf);
    r = try fstest.run(arena, d, &run, "cp", &.{ "-RH", "sl", "h" }, "");
    try testing.expectError(error.NotLink, d.readLink(testing.io, "h", &buf));
    // -u
    try d.writeFile(testing.io, .{ .sub_path = "new", .data = "N" });
    try d.writeFile(testing.io, .{ .sub_path = "old", .data = "O" });
    try d.setTimestamps(testing.io, "new", .{ .modify_timestamp = .{ .new = .{ .nanoseconds = 2_000_000_000 } } });
    try d.setTimestamps(testing.io, "old", .{ .modify_timestamp = .{ .new = .{ .nanoseconds = 1_000_000_000 } } });
    r = try fstest.run(arena, d, &run, "cp", &.{ "-u", "old", "new" }, "");
    try testing.expectEqualStrings("N", try d.readFileAlloc(testing.io, "new", arena, .unlimited));
    r = try fstest.run(arena, d, &run, "cp", &.{ "-u", "new", "old" }, "");
    try testing.expectEqualStrings("N", try d.readFileAlloc(testing.io, "old", arena, .unlimited));
}
