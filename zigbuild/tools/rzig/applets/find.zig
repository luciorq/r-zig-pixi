//! find: walk file trees and act on what matches an expression (POSIX.1-2024
//! find, with GNU find's extensions). The command line is read by
//! find_expr.zig (its header lists the primaries, the options and the
//! operators and the statuses of a bad command line), the -printf and -ls
//! texts are made by find_fmt.zig; this file walks and evaluates.
//!
//! Tests: -name -iname -path -ipath (-wholename) -lname -ilname -regex
//! -iregex (-regextype) -type -xtype (comma lists) -size N[bcwkMG] -empty
//! -newer -anewer -cnewer -newerXY (X and Y of a c m; Y also t for a date,
//! which understands what touch -d does) -mtime -atime -ctime -mmin -amin
//! -cmin -used -perm [-/]MODE (octal or symbolic) -links -inum -uid -gid -user
//! -group (names from /etc/passwd and /etc/group) -nouser -nogroup
//! -readable -writable -executable -samefile -true -false. Actions: -print
//! -print0 -printf -fprint -fprint0 -fprintf -ls -fls -exec -execdir
//! (`;` and `+`; `{}` replaced everywhere in an argument as GNU does, a
//! `+` batch is run when it is full, when the directory changes for
//! -execdir, and at the end) -delete (implies -depth) -prune -quit. Not
//! done, status 2: -ok -okdir, -fstype, -context, -D.
//!
//! The walk: a directory's entries are visited sorted by byte value (GNU
//! find gives the order the file system gives, which is no order at all);
//! a directory is visited before its entries, after them with -depth.
//! -maxdepth N does not descend below depth N, -mindepth N does not test
//! the entries above N, -prune keeps a directory from being entered (it
//! is true, and does nothing with -depth), -xdev (-mount) does not enter
//! a directory on another device than its starting point. -P (the
//! default) follows no link, -H the links on the command line, -L (and
//! -follow) all; a link that cannot be followed is looked at as a link.
//! A directory met again inside itself through links (-L) is a message
//! ("File system loop detected"), status 1, and is not entered. Times:
//! `-mtime n` is the age in whole seconds against n days: `n` from n days
//! to just short of n+1 days, `+n` from n+1 days on, `-n` up to n days (the
//! second of n days itself included, as GNU find has it); n may be a real
//! number (`1.5`). `-mmin
//! n` is an age in the n-th minute (older than n-1 minutes, not older than
//! n); `-n` and `+n` are younger than and older than n of them; -daystart
//! counts from the end of today. Times are written, and dates read, in the
//! zone of TZ (UTC when TZ is not set and /etc/localtime is not there).
//! The age is taken from the time find started.
//!
//! The commands of -exec and -execdir run through exec.runCommand: an
//! applet runs inside this process, with no input (as GNU find gives
//! them /dev/null; a program started from PATH gets the real stdin). The
//! limit of a `+` command line is 128 KiB (32000 bytes on Windows). -exec
//! `;` is true when the command exits 0; the `+` form is always true and
//! a failing command makes find's status 1.
//!
//! The status is 0, or 1 when a path could not be looked at, a file
//! could not be deleted or a `+` command failed.
//!
//! Windows, MSYS2's `.exe` rule (fsmode.exeFile, one function for every applet): a starting point `prog`
//!   is `prog.exe` when nothing is called `prog` (printed as `prog`; `-name` matches the name as written,
//!   the entries below a directory have their own names). Linux and macOS: `prog` is never `prog.exe`.
const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;
const applet = @import("applet.zig");
const exec = @import("exec.zig");
const fsx = @import("fsx.zig");
const fsmode = @import("fsmode.zig");
const fnmatch = @import("fnmatch.zig");
const regex = @import("regex.zig");
const expr = @import("find_expr.zig");
const fmt = @import("find_fmt.zig");
const tzinfo = @import("tzinfo.zig");

const Node = expr.Node;
const Entry = fmt.Entry;

const Anc = struct { dev: u64, ino: u64, path: []const u8 };

const cmd_limit: usize = if (builtin.os.tag == .windows) 32000 else 128 * 1024;

fn cmpNum(cmp: expr.Cmp, have: anytype, want: anytype) bool {
    return switch (cmp) {
        .lt => have < want,
        .eq => have == want,
        .gt => have > want,
    };
}

fn cmpCount(c: expr.Count, have: u64) bool {
    return cmpNum(c.cmp, have, c.n);
}

const Finder = struct {
    ctx: *applet.Ctx,
    prog: *expr.Program,
    names: fsx.Names = .{},
    zone: tzinfo.Zone = tzinfo.Zone.utc,
    status: u8 = 0,
    prune: bool = false,
    start_dev: u64 = 0,
    child_rel: usize = 0,
    start: []const u8 = "",
    origin_ns: i96,
    ancestors: std.ArrayList(Anc) = .empty,
    /// The widths of -ls's columns (they grow with the values seen).
    ls_width: fmt.LsWidths = .{},

    fn warnPath(f: *Finder, path: []const u8, err: anyerror) void {
        f.ctx.warn("'{s}': {s}", .{ path, applet.errText(err) });
        f.status = 1;
    }

    /// What a path is: a link only when it is not followed or cannot be.
    fn statPath(f: *Finder, path: []const u8, follow: bool) !fsx.Info {
        const ctx = f.ctx;
        if (follow) {
            return fsx.stat(ctx.io, ctx.arena, ctx.cwd, path, true) catch |e| switch (e) {
                error.FileNotFound, error.SymLinkLoop, error.NotDir => return fsx.stat(ctx.io, ctx.arena, ctx.cwd, path, false),
                else => return e,
            };
        }
        return fsx.stat(ctx.io, ctx.arena, ctx.cwd, path, false);
    }

    fn walkStart(f: *Finder, path: []const u8) anyerror!void {
        const follow = f.prog.follow != .p;
        const info = f.statPath(f.ctx.exe(path), follow) catch |e| return f.warnPath(path, e); // Windows: `find prog` finds `prog.exe` and prints `prog`
        f.start_dev = info.dev;
        f.start = path;
        f.ancestors.clearRetainingCapacity();
        f.child_rel = if (path.len > 0 and fmt.isSep(path[path.len - 1])) path.len else path.len + 1;
        try f.visit(path, fmt.baseName(path), path.len, 0, info);
    }

    fn visit(f: *Finder, path: []const u8, name: []const u8, rel: usize, depth: usize, info: fsx.Info) anyerror!void {
        const prog = f.prog;
        const is_dir = info.kind == .directory;
        if (is_dir and prog.follow != .p) {
            for (f.ancestors.items) |a| if (a.dev == info.dev and a.ino == info.ino) {
                f.ctx.warn("File system loop detected; '{s}' is part of the same file system loop as '{s}'.", .{ path, a.path });
                f.status = 1;
                return;
            };
        }
        var e: Entry = .{ .ctx = f.ctx, .names = &f.names, .path = path, .name = name, .start = f.start, .rel = rel, .depth = depth, .info = info, .zone = f.zone };
        const in_range = depth >= prog.mindepth;
        var enter = is_dir and (prog.maxdepth == null or depth < prog.maxdepth.?);
        if (enter and prog.xdev and info.dev != f.start_dev) enter = false;
        if (!prog.depth_first) {
            f.prune = false;
            if (in_range) _ = try f.eval(prog.root, &e);
            if (f.prune) enter = false;
            f.prune = false;
            if (enter) try f.descend(path, depth, info);
        } else {
            if (enter) try f.descend(path, depth, info);
            if (in_range) _ = try f.eval(prog.root, &e);
        }
    }

    fn nameLess(_: void, a: []const u8, b: []const u8) bool {
        return std.mem.lessThan(u8, a, b);
    }

    fn descend(f: *Finder, path: []const u8, depth: usize, info: fsx.Info) anyerror!void {
        const ctx = f.ctx;
        var dir = ctx.cwd.openDir(ctx.io, path, .{ .iterate = true }) catch |e| return f.warnPath(path, e);
        var names: std.ArrayList([]const u8) = .empty;
        var it = dir.iterate();
        while (true) {
            const ent = (it.next(ctx.io) catch |e| {
                f.warnPath(path, e);
                break;
            }) orelse break;
            try names.append(ctx.arena, try ctx.arena.dupe(u8, ent.name));
        }
        // the entries are all read: the descriptor is not held while the
        // subdirectories are walked, so a deep tree needs no more than one
        dir.close(ctx.io);
        std.mem.sort([]const u8, names.items, {}, nameLess);
        try f.ancestors.append(ctx.arena, .{ .dev = info.dev, .ino = info.ino, .path = path });
        defer _ = f.ancestors.pop();
        const sep: []const u8 = if (path.len > 0 and fmt.isSep(path[path.len - 1])) "" else "/";
        for (names.items) |n| {
            const child = try std.fmt.allocPrint(ctx.arena, "{s}{s}{s}", .{ path, sep, n });
            const ci = f.statPath(child, f.prog.follow == .l) catch |e| {
                f.warnPath(child, e);
                continue;
            };
            try f.visit(child, child[child.len - n.len ..], f.child_rel, depth + 1, ci);
        }
    }

    // ---- evaluation

    fn eval(f: *Finder, n: *const Node, e: *Entry) anyerror!bool {
        switch (n.*) {
            .t => |t| return f.test_(t, e),
            .action => |a| return f.action(a, e),
            .not => |c| return !(try f.eval(c, e)),
            .and_ => |p| {
                if (!(try f.eval(p[0], e))) return false;
                return f.eval(p[1], e);
            },
            .or_ => |p| {
                if (try f.eval(p[0], e)) return true;
                return f.eval(p[1], e);
            },
            .comma => |p| {
                _ = try f.eval(p[0], e);
                return f.eval(p[1], e);
            },
        }
    }

    fn timeOf(info: fsx.Info, w: expr.Which) fsx.Ts {
        return switch (w) {
            .a => info.atime,
            .c => info.ctime,
            .m => info.mtime,
        };
    }

    fn matches(pat: expr.Pat, text: []const u8) bool {
        // fnmatch(3) as find uses it: a pattern ending in a lone backslash matches nothing
        var bs: usize = 0;
        while (bs < pat.text.len and pat.text[pat.text.len - 1 - bs] == '\\') bs += 1;
        if (bs % 2 == 1) return false;
        return fnmatch.match(pat.text, text, .{ .casefold = pat.fold });
    }

    fn test_(f: *Finder, t: expr.Test, e: *Entry) anyerror!bool {
        const ctx = f.ctx;
        const info = e.info;
        switch (t) {
            .always => |b| return b,
            .name => |p| return matches(p, e.name),
            .path => |p| return matches(p, e.path),
            .lname => |p| {
                if (info.kind != .sym_link) return false;
                var buf: [Io.Dir.max_path_bytes]u8 = undefined;
                const n = ctx.cwd.readLink(ctx.io, e.path, &buf) catch return false;
                return matches(p, buf[0..n]);
            },
            .regex => |re| {
                const m = (try regex.matchAt(re, ctx.arena, e.path, 0, .{})) orelse return false;
                return m.span.end == e.path.len;
            },
            .kind => |k| {
                var kind = info.kind;
                if (k.x) {
                    // the type the other way of following links gives; a link
                    // that cannot be followed stays a link
                    const other = fsx.stat(ctx.io, ctx.arena, ctx.cwd, e.path, f.prog.follow != .l) catch null;
                    if (other) |o| kind = o.kind;
                }
                return expr.kindBit(kind) & k.mask != 0;
            },
            .size => |s| {
                const units = (info.size + s.unit - 1) / s.unit;
                return cmpCount(s.c, units);
            },
            .empty => {
                if (info.kind == .file) return info.size == 0;
                if (info.kind != .directory) return false;
                var dir = ctx.cwd.openDir(ctx.io, e.path, .{ .iterate = true }) catch return false;
                defer dir.close(ctx.io);
                var it = dir.iterate();
                const first = it.next(ctx.io) catch return false;
                return first == null;
            },
            .newer => |n| {
                const ts = timeOf(info, n.which);
                return ts.sec > n.ref.sec or (ts.sec == n.ref.sec and ts.nsec > n.ref.nsec);
            },
            .age => |a| {
                const ts = timeOf(info, a.which);
                const age: i96 = f.origin_ns - (@as(i96, ts.sec) * 1_000_000_000 + ts.nsec);
                if (a.minutes) {
                    // an age in the n-th minute: older than n-1 and not older than n
                    const minute: i96 = 60_000_000_000;
                    if (@trunc(a.x) == a.x and @abs(a.x) < 1e9) {
                        const n: i96 = @intFromFloat(a.x);
                        return switch (a.cmp) {
                            .lt => age < n * minute,
                            .gt => age > n * minute,
                            .eq => age > (n - 1) * minute and age <= n * minute,
                        };
                    }
                    const have: f64 = @floatFromInt(age);
                    const want = a.x * 60e9;
                    return switch (a.cmp) {
                        .lt => have < want,
                        .gt => have > want,
                        .eq => have > want - 60e9 and have <= want,
                    };
                }
                // days: the age in whole seconds against x days. `n` is a day
                // from n days on, `+n` from n+1 days on, `-n` up to n days
                // (the second of n days itself included), as GNU find does.
                const secs: f64 = @floatFromInt(@divFloor(age, 1_000_000_000));
                const want = a.x * 86400.0;
                return switch (a.cmp) {
                    .lt => secs <= want,
                    .gt => secs >= want + 86400.0,
                    .eq => secs >= want and secs < want + 86400.0,
                };
            },
            .perm => |p| {
                const mode = info.mode & 0o7777;
                return switch (p.how) {
                    .exact => mode == p.bits,
                    .all => mode & p.bits == p.bits,
                    .any => p.bits == 0 or mode & p.bits != 0,
                };
            },
            .used => |c| {
                // days from the status change to the access, as -mmin counts them:
                // `n` is more than n-1 and not more than n days; never for an access
                // that was not after it
                const day: i96 = 86_400_000_000_000;
                const delta: i96 = (@as(i96, info.atime.sec) - info.ctime.sec) * 1_000_000_000 + (@as(i96, info.atime.nsec) - info.ctime.nsec);
                if (delta <= 0) return false;
                const n: i96 = c.n;
                return switch (c.cmp) {
                    .lt => delta < n * day,
                    .gt => delta > n * day,
                    .eq => delta > (n - 1) * day and delta <= n * day,
                };
            },
            .links => |c| return cmpCount(c, info.nlink),
            .inum => |c| return cmpCount(c, info.ino),
            .uid => |c| return cmpCount(c, info.uid),
            .gid => |c| return cmpCount(c, info.gid),
            .nouser => return builtin.os.tag != .windows and f.names.user(ctx, info.uid) == null,
            .nogroup => return builtin.os.tag != .windows and f.names.groupName(ctx, info.gid) == null,
            .readable => return access(ctx, if (e.depth == 0) ctx.exe(e.path) else e.path, .{ .read = true }),
            .writable => return fsmode.canWrite(ctx.io, ctx.arena, ctx.cwd, if (e.depth == 0) ctx.exe(e.path) else e.path),
            .executable => return if (builtin.os.tag == .windows) fsmode.winExecutable(ctx, if (e.depth == 0) ctx.exe(e.path) else e.path) else access(ctx, e.path, .{ .execute = true }),
            .samefile => |s| return info.dev == s.dev and info.ino == s.ino,
        }
    }

    fn access(ctx: *applet.Ctx, path: []const u8, o: Io.Dir.AccessOptions) bool {
        fsmode.access(ctx.io, ctx.cwd, path, o) catch return false;
        return true;
    }

    // ---- actions

    fn action(f: *Finder, a: expr.Action, e: *Entry) anyerror!bool {
        const ctx = f.ctx;
        switch (a) {
            .print => |p| {
                const w = if (p.sink) |s| s.w else ctx.out;
                try w.writeAll(e.path);
                try w.writeByte(if (p.nul) 0 else '\n');
                return true;
            },
            .printf => |p| {
                const w = if (p.sink) |s| s.w else ctx.out;
                try fmt.render(p.fmt, w, e);
                return true;
            },
            .ls => |sink| {
                const w = if (sink) |s| s.w else ctx.out;
                try fmt.writeLs(w, e, @intCast(@divFloor(f.prog.now_ns, 1_000_000_000)), &f.ls_width);
                return true;
            },
            .exec => |x| return f.runExec(x, e),
            .delete => return f.delete(e),
            .prune => {
                // with -depth the directory is entered already: nothing to do
                if (!f.prog.depth_first) f.prune = true;
                return true;
            },
            .quit => {
                try f.flushAll();
                return error.Quit;
            },
        }
    }

    fn delete(f: *Finder, e: *Entry) anyerror!bool {
        const ctx = f.ctx;
        if (std.mem.eql(u8, e.path, ".")) return true;
        const real = if (e.depth == 0) ctx.exe(e.path) else e.path; // Windows: a starting point `prog` may be `prog.exe`
        const own = fsx.stat(ctx.io, ctx.arena, ctx.cwd, real, false) catch |err| {
            ctx.warn("cannot delete '{s}': {s}", .{ e.path, applet.errText(err) });
            f.status = 1;
            return false;
        };
        const res = if (own.kind == .directory) ctx.cwd.deleteDir(ctx.io, real) else ctx.cwd.deleteFile(ctx.io, real);
        res catch |err| {
            var last = err;
            if (builtin.os.tag == .windows) {
                // a read-only file, or a link to a directory
                if (err == error.AccessDenied or err == error.PermissionDenied) {
                    if (fsmode.setMode(ctx, real, 0o666)) |_| {
                        if (ctx.cwd.deleteFile(ctx.io, real)) |_| return true else |e2| last = e2;
                    } else |_| {}
                } else if (err == error.IsDir) {
                    if (ctx.cwd.deleteDir(ctx.io, real)) |_| return true else |e2| last = e2;
                }
            }
            ctx.warn("cannot delete '{s}': {s}", .{ e.path, applet.errText(last) });
            f.status = 1;
            return false;
        };
        return true;
    }

    /// The text `{}` stands for.
    fn placeholder(arena: std.mem.Allocator, x: *expr.Exec, path: []const u8) ![]const u8 {
        if (!x.dir) return path;
        const base = fmt.baseName(path);
        if (base.len > 0 and fmt.isSep(base[0])) return base;
        return std.fmt.allocPrint(arena, "./{s}", .{base});
    }

    /// The directory of a path, as -execdir runs in.
    fn dirOf(path: []const u8) []const u8 {
        const c = fmt.core(path);
        if (c.len == 0) return if (path.len > 0) path[0..1] else ".";
        var i = c.len;
        while (i > 0) {
            i -= 1;
            if (fmt.isSep(c[i])) return if (i == 0) c[0..1] else c[0..i];
        }
        return ".";
    }

    fn replaceAll(arena: std.mem.Allocator, arg: []const u8, rep: []const u8) ![]const u8 {
        if (std.mem.eql(u8, arg, "{}")) return rep;
        if (std.mem.indexOf(u8, arg, "{}") == null) return arg;
        return std.mem.replaceOwned(u8, arena, arg, "{}", rep);
    }

    fn baseSize(x: *const expr.Exec) usize {
        var n: usize = 0;
        for (x.argv) |a| n += a.len + 1;
        return n;
    }

    fn runExec(f: *Finder, x: *expr.Exec, e: *Entry) anyerror!bool {
        const arena = f.ctx.arena;
        const rep = try placeholder(arena, x, e.path);
        if (x.plus) {
            if (x.dir) {
                const d = dirOf(e.path);
                if (x.cur_dir) |cd| if (!std.mem.eql(u8, cd, d)) try f.flushExec(x);
                x.cur_dir = d;
            }
            if (x.items.items.len == 0) x.size = baseSize(x);
            if (x.items.items.len > 0 and x.size + rep.len + 1 > cmd_limit) try f.flushExec(x);
            if (x.items.items.len == 0) x.size = baseSize(x);
            try x.items.append(arena, rep);
            x.size += rep.len + 1;
            return true;
        }
        const argv = try arena.alloc([]const u8, x.argv.len);
        for (x.argv, 0..) |a, i| argv[i] = try replaceAll(arena, a, rep);
        const st = try f.runIn(x, if (x.dir) dirOf(e.path) else null, argv);
        return st == 0;
    }

    fn runIn(f: *Finder, x: *const expr.Exec, dir: ?[]const u8, argv: []const []const u8) anyerror!u8 {
        _ = x;
        const ctx = f.ctx;
        var sub = ctx.*;
        var empty: Io.Reader = .fixed("");
        sub.in = &empty;
        var opened: ?Io.Dir = null;
        defer if (opened) |d| d.close(ctx.io);
        if (dir) |d| if (!std.mem.eql(u8, d, ".")) {
            opened = ctx.cwd.openDir(ctx.io, d, .{}) catch |err| {
                f.warnPath(d, err);
                return 1;
            };
            sub.cwd = opened.?;
        };
        return exec.runCommand(&sub, argv, null);
    }

    fn flushExec(f: *Finder, x: *expr.Exec) anyerror!void {
        if (x.items.items.len == 0) return;
        const arena = f.ctx.arena;
        const argv = try arena.alloc([]const u8, x.argv.len + x.items.items.len);
        @memcpy(argv[0..x.argv.len], x.argv);
        @memcpy(argv[x.argv.len..], x.items.items);
        x.items.clearRetainingCapacity();
        x.size = 0;
        const st = try f.runIn(x, if (x.dir) x.cur_dir else null, argv);
        if (st != 0) f.status = 1;
    }

    fn flushAll(f: *Finder) anyerror!void {
        for (f.prog.execs) |x| if (x.plus) try f.flushExec(x);
    }
};

pub fn run(ctx: *applet.Ctx, args: []const []const u8) anyerror!u8 {
    const now = Io.Timestamp.now(ctx.io, .real);
    var status: u8 = 0;
    var prog = expr.parse(ctx, args, now.nanoseconds, &status) catch |e| switch (e) {
        error.Bad => return status,
        else => |o| return o,
    };
    const zone = tzinfo.load(ctx.arena, ctx.io, ctx.cwd, ctx.env.get("TZ"));
    var origin = now.nanoseconds;
    if (prog.daystart) {
        // the end of today in the local zone
        const secs: i64 = @intCast(@divFloor(now.nanoseconds, 1_000_000_000));
        const local = secs + zone.at(secs).offset;
        origin = @as(i96, zone.localToUtcForward((@divFloor(local, 86400) + 1) * 86400)) * 1_000_000_000;
    }
    var f: Finder = .{ .ctx = ctx, .prog = &prog, .origin_ns = origin, .zone = zone };
    var failure: ?anyerror = null;
    for (prog.paths) |path| {
        f.walkStart(path) catch |e| {
            if (e != error.Quit) failure = e;
            break;
        };
    }
    if (failure == null) f.flushAll() catch |e| {
        failure = e;
    };
    for (prog.sinks) |s| {
        s.w.flush() catch |e| {
            if (failure == null) failure = e;
        };
        if (s.file) |file| file.close(ctx.io);
    }
    if (failure) |e| return e;
    return f.status;
}

// ---------------------------------------------------------------------
// tests

const testing = std.testing;
const fstest = @import("fstest.zig");

pub const test_table = [_]applet.Entry{
    .{ .name = "echo", .run = &@import("echo.zig").run },
    .{ .name = "cat", .run = &@import("cat.zig").run },
    .{ .name = "printf", .run = &@import("printf.zig").run },
    .{ .name = "true", .run = &@import("true.zig").run },
    .{ .name = "false", .run = &@import("true.zig").runFalse },
    .{ .name = "rm", .run = &@import("rm.zig").run },
    .{ .name = "touch", .run = &@import("touch.zig").run },
    .{ .name = "chmod", .run = &@import("chmod.zig").run },
    .{ .name = "pwd", .run = &@import("pwd.zig").run },
    .{ .name = "basename", .run = &@import("basename.zig").run },
    .{ .name = "dirname", .run = &@import("dirname.zig").run },
    .{ .name = "wc", .run = &@import("wc.zig").run },
    .{ .name = "head", .run = &@import("head.zig").run },
    .{ .name = "tail", .run = &@import("tail.zig").run },
    .{ .name = "ls", .run = &@import("ls.zig").run },
    .{ .name = "seq", .run = &@import("seq.zig").run },
    .{ .name = "cp", .run = &@import("cp.zig").run },
    .{ .name = "mv", .run = &@import("mv.zig").run },
    .{ .name = "mkdir", .run = &@import("mkdir.zig").run },
    .{ .name = "rmdir", .run = &@import("rmdir.zig").run },
    .{ .name = "ln", .run = &@import("ln.zig").run },
    .{ .name = "sort", .run = &@import("sort.zig").run },
    .{ .name = "tr", .run = &@import("tr.zig").run },
    .{ .name = "test", .run = &@import("test.zig").run },
    .{ .name = "[", .run = &@import("test.zig").runBracket },
    .{ .name = "stat", .run = &@import("stat.zig").run },
};

const Fixture = struct {
    arena_state: std.heap.ArenaAllocator,
    tmp: testing.TmpDir,
    tz: []const u8,

    fn init(fx: *Fixture) void {
        fx.tz = "UTC";
        fx.arena_state = .init(testing.allocator);
        fx.tmp = testing.tmpDir(.{ .iterate = true });
    }
    fn deinit(fx: *Fixture) void {
        fx.tmp.cleanup();
        fx.arena_state.deinit();
    }
    fn file(fx: *Fixture, path: []const u8, data: []const u8) !void {
        if (std.fs.path.dirname(path)) |d| try fx.tmp.dir.createDirPath(testing.io, d);
        try fx.tmp.dir.writeFile(testing.io, .{ .sub_path = path, .data = data });
    }
    fn dir(fx: *Fixture, path: []const u8) !void {
        try fx.tmp.dir.createDirPath(testing.io, path);
    }
    fn times(fx: *Fixture, path: []const u8, atime: i64, mtime: i64) !void {
        const mk = struct {
            fn ts(sec: i64) Io.File.SetTimestamp {
                return .{ .new = .{ .nanoseconds = @as(i96, sec) * 1_000_000_000 } };
            }
        };
        try fsmode.setTimesAt(testing.io, fx.arena_state.allocator(), fx.tmp.dir, path, mk.ts(atime), mk.ts(mtime));
    }
    fn go(fx: *Fixture, status: u8, args: []const []const u8) ![]const u8 {
        const a = fx.arena_state.allocator();
        const r = try runWithTable(a, fx.tmp.dir, fx.tz, args);
        if (r.status != status) {
            std.debug.print("find {any}: status {d}, wanted {d}; stderr: {s}\n", .{ args, r.status, status, r.err });
            return error.TestUnexpectedResult;
        }
        return r.out;
    }
};

fn runWithTable(arena: std.mem.Allocator, dir: Io.Dir, tz: []const u8, args: []const []const u8) !fstest.Result {
    const env = try arena.create(std.process.Environ.Map);
    env.* = .init(arena);
    try env.put("TZ", tz);
    var in: Io.Reader = .fixed("");
    const out = try arena.create(Io.Writer.Allocating);
    out.* = .init(arena);
    const err = try arena.create(Io.Writer.Allocating);
    err.* = .init(arena);
    var ctx: applet.Ctx = .{ .io = testing.io, .arena = arena, .env = env, .name = "find", .in = &in, .out = &out.writer, .err = &err.writer, .cwd = dir, .table = &test_table };
    const status = run(&ctx, args) catch |e| blk: {
        err.writer.print("find: error {t}\n", .{e}) catch {};
        break :blk 125;
    };
    return .{ .status = status, .out = out.written(), .err = err.written() };
}

fn tree(fx: *Fixture) !void {
    try fx.file("t/a/b/f", "hello");
    try fx.file("t/a/g.txt", "");
    try fx.file("t/c/h.txt", "0123456789");
    try fx.file("t/top", "x");
    try fx.dir("t/empty");
}

test "walk order: sorted, pre-order and post-order, depth limits" {
    var fx: Fixture = undefined;
    fx.init();
    defer fx.deinit();
    try tree(&fx);
    try testing.expectEqualStrings("t\nt/a\nt/a/b\nt/a/b/f\nt/a/g.txt\nt/c\nt/c/h.txt\nt/empty\nt/top\n", try fx.go(0, &.{"t"}));
    try testing.expectEqualStrings("t/a/b/f\nt/a/b\nt/a/g.txt\nt/a\nt/c/h.txt\nt/c\nt/empty\nt/top\nt\n", try fx.go(0, &.{ "t", "-depth" }));
    try testing.expectEqualStrings("t\nt/a\nt/c\nt/empty\nt/top\n", try fx.go(0, &.{ "t", "-maxdepth", "1" }));
    try testing.expectEqualStrings("t/a/b\nt/a/g.txt\nt/c/h.txt\n", try fx.go(0, &.{ "t", "-mindepth", "2", "-maxdepth", "2" }));
    try testing.expectEqualStrings("t\n", try fx.go(0, &.{ "t", "-maxdepth", "0" }));
    try testing.expectEqualStrings("t/a\nt/c\nt/empty\nt/top\n", try fx.go(0, &.{ "t", "-mindepth", "1", "-maxdepth", "1" }));
    // two starting points, in the order given; a trailing slash is kept
    try testing.expectEqualStrings("t/top\nt/c/\nt/c/h.txt\n", try fx.go(0, &.{ "t/top", "t/c/" }));
    // no path: the current directory
    try testing.expectEqualStrings(".\n./t\n", try fx.go(0, &.{ "-maxdepth", "1" }));
    // a path that is not there: a message, status 1, the others still done
    try testing.expectEqualStrings("t/top\n", try fx.go(1, &.{ "nonexistent", "t/top" }));
}

test "prune, quit, and the default -print" {
    var fx: Fixture = undefined;
    fx.init();
    defer fx.deinit();
    try tree(&fx);
    try testing.expectEqualStrings("t\nt/a\nt/a/g.txt\nt/c\nt/c/h.txt\nt/empty\nt/top\n", try fx.go(0, &.{ "t", "-name", "b", "-prune", "-o", "-print" }));
    try testing.expectEqualStrings("t\nt/c\nt/c/h.txt\nt/empty\nt/top\n", try fx.go(0, &.{ "t", "-path", "t/a", "-prune", "-o", "-print" }));
    try testing.expectEqualStrings("t/a/b\n", try fx.go(0, &.{ "t", "-name", "b", "-print", "-quit" }));
    try testing.expectEqualStrings("", try fx.go(0, &.{ "t", "-quit" }));
    try testing.expectEqualStrings("t/a\n", try fx.go(0, &.{ "t", "-name", "a", "-prune" }));
    // -prune does nothing with -depth, and is true
    try testing.expectEqualStrings("t/a/b\n", try fx.go(0, &.{ "t", "-depth", "-name", "a", "-prune", "-o", "-name", "b", "-print", "-o", "-name", "a", "-print" }));
    // operators: , ! ( ) -o
    try testing.expectEqualStrings("t/top\nt/top\n", try fx.go(0, &.{ "t", "-name", "top", "(", "-print", ",", "-print", ")" }));
    try testing.expectEqualStrings("t/a/g.txt\nt/c/h.txt\n", try fx.go(0, &.{ "t", "!", "-type", "d", "-a", "(", "-name", "g*", "-o", "-name", "h*", ")" }));
}

test "name, path, regex, type" {
    var fx: Fixture = undefined;
    fx.init();
    defer fx.deinit();
    try tree(&fx);
    try testing.expectEqualStrings("t/a/g.txt\nt/c/h.txt\n", try fx.go(0, &.{ "t", "-name", "*.txt" }));
    try testing.expectEqualStrings("t/a/g.txt\n", try fx.go(0, &.{ "t", "-iname", "G.TXT" }));
    try testing.expectEqualStrings("t/a\nt/a/b\nt/a/b/f\nt/a/g.txt\n", try fx.go(0, &.{ "t", "-path", "t/a*" }));
    try testing.expectEqualStrings("t/a/b\n", try fx.go(0, &.{ "t", "-wholename", "*/a/b" }));
    try testing.expectEqualStrings("t/a/b\n", try fx.go(0, &.{ "t", "-ipath", "T/A/B" }));
    try testing.expectEqualStrings("t/a/g.txt\nt/c/h.txt\n", try fx.go(0, &.{ "t", "-regex", ".*\\.txt" }));
    try testing.expectEqualStrings("", try fx.go(0, &.{ "t", "-regex", "g.txt" }));
    try testing.expectEqualStrings("t/a/g.txt\n", try fx.go(0, &.{ "t", "-regextype", "posix-extended", "-regex", "t/(a|b)/g\\.txt" }));
    try testing.expectEqualStrings("t/a/g.txt\n", try fx.go(0, &.{ "t", "-regextype", "emacs", "-regex", "t/a/g\\.t+xt" }));
    try testing.expectEqualStrings("t/a/g.txt\n", try fx.go(0, &.{ "t", "-regextype", "posix-basic", "-iregex", "T/A/G\\.TXT" }));
    try testing.expectEqualStrings("t\nt/a\nt/a/b\nt/c\nt/empty\n", try fx.go(0, &.{ "t", "-type", "d" }));
    try testing.expectEqualStrings("t/a/b/f\nt/a/g.txt\nt/c/h.txt\nt/top\n", try fx.go(0, &.{ "t", "-type", "f" }));
    try testing.expectEqualStrings("t/a/b\nt/a/b/f\n", try fx.go(0, &.{ "t", "-name", "b", "-o", "-name", "f" }));
    try testing.expectEqualStrings("t/a/b\nt/a/b/f\nt/a/g.txt\n", try fx.go(0, &.{ "t/a", "-type", "d,f", "!", "-name", "a" }));
}

test "size, empty, links, perm, inum, samefile" {
    var fx: Fixture = undefined;
    fx.init();
    defer fx.deinit();
    try tree(&fx);
    // sizes round up to the unit: 5 bytes is one block, one k, 5c
    try testing.expectEqualStrings("t/a/b/f\n", try fx.go(0, &.{ "t", "-type", "f", "-size", "5c" }));
    try testing.expectEqualStrings("t/a/b/f\nt/c/h.txt\nt/top\n", try fx.go(0, &.{ "t", "-type", "f", "-size", "1" }));
    try testing.expectEqualStrings("t/a/g.txt\n", try fx.go(0, &.{ "t", "-type", "f", "-size", "0" }));
    try testing.expectEqualStrings("t/a/b/f\nt/c/h.txt\nt/top\n", try fx.go(0, &.{ "t", "-type", "f", "-size", "+0" }));
    try testing.expectEqualStrings("t/c/h.txt\n", try fx.go(0, &.{ "t", "-type", "f", "-size", "+5c" }));
    try testing.expectEqualStrings("t/a/b/f\nt/a/g.txt\nt/top\n", try fx.go(0, &.{ "t", "-type", "f", "-size", "-10c" }));
    try testing.expectEqualStrings("t/a/b/f\n", try fx.go(0, &.{ "t", "-size", "3w" }));
    try testing.expectEqualStrings("t/a/g.txt\nt/empty\n", try fx.go(0, &.{ "t", "-empty" }));
    const io = testing.io;
    if (builtin.os.tag == .windows) return windowsPermAndLinks(&fx);
    try fsmode.setPermsAt(io, fx.tmp.dir, "t/top", 0o640);
    try fsmode.setPermsAt(io, fx.tmp.dir, "t/c/h.txt", 0o755);
    try fsmode.setPermsAt(io, fx.tmp.dir, "t/a/g.txt", 0o644);
    try fsmode.setPermsAt(io, fx.tmp.dir, "t/a/b/f", 0o600);
    try testing.expectEqualStrings("t/top\n", try fx.go(0, &.{ "t", "-perm", "640" }));
    try testing.expectEqualStrings("t/c/h.txt\n", try fx.go(0, &.{ "t", "-type", "f", "-perm", "-111" }));
    try testing.expectEqualStrings("t/a/g.txt\nt/c/h.txt\nt/top\n", try fx.go(0, &.{ "t", "-type", "f", "-perm", "-u=r,g=r" }));
    try testing.expectEqualStrings("t/a/g.txt\nt/c/h.txt\n", try fx.go(0, &.{ "t", "-type", "f", "-perm", "/o=r" }));
    try testing.expectEqualStrings("t/c/h.txt\n", try fx.go(0, &.{ "t", "-type", "f", "-perm", "/o+x" }));
    try testing.expectEqualStrings("t/c/h.txt\n", try fx.go(0, &.{ "t", "-type", "f", "-perm", "u=rwx,go=rx" }));
    // hard links (files only: an empty directory has 1 or 2 links, by the file system)
    try fx.tmp.dir.hardLink("t/top", fx.tmp.dir, "t/top2", io, .{});
    try testing.expectEqualStrings("t/top\nt/top2\n", try fx.go(0, &.{ "t", "-type", "f", "-links", "2" }));
    try testing.expectEqualStrings("t/top\nt/top2\n", try fx.go(0, &.{ "t", "-samefile", "t/top" }));
    const st = try fsx.stat(io, fx.arena_state.allocator(), fx.tmp.dir, "t/top", false);
    const want = try std.fmt.allocPrint(fx.arena_state.allocator(), "{d}", .{st.ino});
    try testing.expectEqualStrings("t/top\nt/top2\n", try fx.go(0, &.{ "t", "-inum", want }));
    try testing.expectEqualStrings("t/top\nt/top2\n", try fx.go(0, &.{ "t", "-type", "f", "-links", "+1" }));
}

/// The rest of the size test where there are no modes beyond the read-only attribute
/// (-perm sees 444 and 666 only; the owner's write bit is what counts) and hard links
/// are CreateHardLinkW's.
fn windowsPermAndLinks(fx: *Fixture) !void {
    const io = testing.io;
    const a = fx.arena_state.allocator();
    try fsmode.setPermsAt(io, fx.tmp.dir, "t/top", 0o444);
    try testing.expectEqualStrings("t/top\n", try fx.go(0, &.{ "t", "-type", "f", "-perm", "444" }));
    try testing.expectEqualStrings("t/a/b/f\nt/a/g.txt\nt/c/h.txt\n", try fx.go(0, &.{ "t", "-type", "f", "-perm", "666" }));
    try testing.expectEqualStrings("t/top\n", try fx.go(0, &.{ "t", "-type", "f", "!", "-writable" }));
    try fsmode.setPermsAt(io, fx.tmp.dir, "t/top", 0o666);
    var env: std.process.Environ.Map = .init(a);
    var in: Io.Reader = .fixed("");
    var out: Io.Writer.Allocating = .init(a);
    var ctx: applet.Ctx = .{ .io = io, .arena = a, .env = &env, .name = "find", .in = &in, .out = &out.writer, .err = &out.writer, .cwd = fx.tmp.dir };
    try fsmode.hardLink(&ctx, "t/top", "t/top2", true);
    try testing.expectEqualStrings("t/top\nt/top2\n", try fx.go(0, &.{ "t", "-type", "f", "-links", "2" }));
    try testing.expectEqualStrings("t/top\nt/top2\n", try fx.go(0, &.{ "t", "-samefile", "t/top" }));
    const st = try fsx.stat(io, a, fx.tmp.dir, "t/top", false);
    const want = try std.fmt.allocPrint(a, "{d}", .{st.ino});
    try testing.expectEqualStrings("t/top\nt/top2\n", try fx.go(0, &.{ "t", "-inum", want }));
}

test "times: -newer, -mtime, -mmin, -daystart" {
    var fx: Fixture = undefined;
    fx.init();
    defer fx.deinit();
    try fx.file("old", "");
    try fx.file("mid", "");
    try fx.file("new", "");
    const now: i64 = @intCast(@divFloor(Io.Timestamp.now(testing.io, .real).nanoseconds, 1_000_000_000));
    try fx.times("old", now - 5 * 86400 - 100, now - 5 * 86400 - 100);
    try fx.times("mid", now - 30 * 3600, now - 30 * 3600);
    try fx.times("new", now - 90, now - 90);
    try testing.expectEqualStrings("./new\n", try fx.go(0, &.{ ".", "-type", "f", "-newer", "mid" }));
    try testing.expectEqualStrings("./mid\n./new\n", try fx.go(0, &.{ ".", "-type", "f", "-newer", "old" }));
    try testing.expectEqualStrings("", try fx.go(0, &.{ ".", "-type", "f", "-newer", "new" }));
    try testing.expectEqualStrings("./mid\n./new\n", try fx.go(0, &.{ ".", "-type", "f", "-anewer", "old" }));
    try testing.expectEqualStrings("./mid\n./new\n./old\n", try fx.go(0, &.{ ".", "-type", "f", "-newerat", "@1" }));
    try testing.expectEqualStrings("./mid\n./new\n", try fx.go(0, &.{ ".", "-type", "f", "-newermm", "old" }));
    // days: new is 0 days old, mid 1, old 5 (rounded down)
    try testing.expectEqualStrings("./new\n", try fx.go(0, &.{ ".", "-type", "f", "-mtime", "0" }));
    try testing.expectEqualStrings("./mid\n", try fx.go(0, &.{ ".", "-type", "f", "-mtime", "1" }));
    try testing.expectEqualStrings("./old\n", try fx.go(0, &.{ ".", "-type", "f", "-mtime", "5" }));
    try testing.expectEqualStrings("./mid\n./old\n", try fx.go(0, &.{ ".", "-type", "f", "-mtime", "+0" }));
    try testing.expectEqualStrings("./new\n", try fx.go(0, &.{ ".", "-type", "f", "-mtime", "-1" }));
    try testing.expectEqualStrings("./mid\n./new\n", try fx.go(0, &.{ ".", "-type", "f", "-mtime", "-2" }));
    // minutes: 90 seconds is in the 2nd minute
    try testing.expectEqualStrings("./new\n", try fx.go(0, &.{ ".", "-type", "f", "-mmin", "2" }));
    try testing.expectEqualStrings("", try fx.go(0, &.{ ".", "-type", "f", "-mmin", "1" }));
    try testing.expectEqualStrings("./new\n", try fx.go(0, &.{ ".", "-type", "f", "-mmin", "-2" }));
    try testing.expectEqualStrings("./mid\n./old\n", try fx.go(0, &.{ ".", "-type", "f", "-mmin", "+2" }));
    try testing.expectEqualStrings("", try fx.go(0, &.{ ".", "-type", "f", "-newermt", "@99999999999" }));
    // -daystart counts from the end of today: a file of the last minutes is 0 days old
    // (unless the clock is just past midnight)
    if (@mod(now, 86400) > 300) {
        try testing.expectEqualStrings("./new\n", try fx.go(0, &.{ ".", "-type", "f", "-daystart", "-mtime", "0" }));
    }
}

test "-mtime and -mmin take real numbers" {
    var fx: Fixture = undefined;
    fx.init();
    defer fx.deinit();
    try fx.file("f", "");
    const now: i64 = @intCast(@divFloor(Io.Timestamp.now(testing.io, .real).nanoseconds, 1_000_000_000));
    // 1.5 days and 1000 seconds old
    try fx.times("f", now - 129600 - 1000, now - 129600 - 1000);
    const cases = [_]struct { arg: []const u8, match: bool }{
        .{ .arg = "1", .match = true },
        .{ .arg = "1.5", .match = true },
        .{ .arg = "1.6", .match = false },
        .{ .arg = "0x1p0", .match = true },
        .{ .arg = "1e0", .match = true },
        .{ .arg = ".5", .match = false },
        .{ .arg = "0.5", .match = false },
        .{ .arg = " 1", .match = true },
        .{ .arg = "+0.5", .match = true },
        .{ .arg = "+1", .match = false },
        .{ .arg = "+1.5", .match = false },
        .{ .arg = "-1.5", .match = false },
        .{ .arg = "-1.6", .match = true },
        .{ .arg = "-inf", .match = true },
        .{ .arg = "+inf", .match = false },
        .{ .arg = "+-1", .match = true },
        .{ .arg = "--1", .match = false },
    };
    for (cases) |c| {
        const got = try fx.go(0, &.{ ".", "-type", "f", "-mtime", c.arg });
        testing.expectEqualStrings(if (c.match) "./f\n" else "", got) catch |e| {
            std.debug.print("-mtime {s}\n", .{c.arg});
            return e;
        };
    }
    // 130600 seconds are 2176.67 minutes: in the 2177th
    const mins = [_]struct { arg: []const u8, match: bool }{
        .{ .arg = "2177", .match = true },
        .{ .arg = "2176.8", .match = true },
        .{ .arg = "2176", .match = false },
        .{ .arg = "+2176.5", .match = true },
        .{ .arg = "+2177", .match = false },
        .{ .arg = "-2177", .match = true },
        .{ .arg = "-2176", .match = false },
    };
    for (mins) |c| {
        const got = try fx.go(0, &.{ ".", "-type", "f", "-mmin", c.arg });
        testing.expectEqualStrings(if (c.match) "./f\n" else "", got) catch |e| {
            std.debug.print("-mmin {s}\n", .{c.arg});
            return e;
        };
    }
    try testing.expectEqualStrings("", try fx.go(1, &.{ ".", "-mtime", "nan" }));
    try testing.expectEqualStrings("", try fx.go(1, &.{ ".", "-mtime", "1e400" }));
    try testing.expectEqualStrings("", try fx.go(1, &.{ ".", "-mtime", "1d" }));
}

test "-used: days from the status change to the access" {
    var fx: Fixture = undefined;
    fx.init();
    defer fx.deinit();
    try fx.file("f1", "");
    try fx.file("f25", "");
    try fx.file("f_1", "");
    const now: i64 = @intCast(@divFloor(Io.Timestamp.now(testing.io, .real).nanoseconds, 1_000_000_000));
    // the status change is now (setting the times is one): the access is 1 hour, 25 hours ahead
    try fx.times("f1", now + 3600, now);
    try fx.times("f25", now + 25 * 3600, now);
    try fx.times("f_1", now - 3600, now);
    try testing.expectEqualStrings("./f1\n", try fx.go(0, &.{ ".", "-type", "f", "-used", "1", "-name", "f1" }));
    try testing.expectEqualStrings("./f1\n", try fx.go(0, &.{ ".", "-type", "f", "-used", "-1", "-name", "f1" }));
    try testing.expectEqualStrings("./f1\n", try fx.go(0, &.{ ".", "-type", "f", "-used", "+0", "-name", "f1" }));
    try testing.expectEqualStrings("", try fx.go(0, &.{ ".", "-type", "f", "-used", "0", "-name", "f1" }));
    try testing.expectEqualStrings("", try fx.go(0, &.{ ".", "-type", "f", "-used", "+1", "-name", "f1" }));
    try testing.expectEqualStrings("./f25\n", try fx.go(0, &.{ ".", "-type", "f", "-used", "2", "-name", "f25" }));
    try testing.expectEqualStrings("./f25\n", try fx.go(0, &.{ ".", "-type", "f", "-used", "+1", "-name", "f25" }));
    try testing.expectEqualStrings("", try fx.go(0, &.{ ".", "-type", "f", "-used", "-1", "-name", "f25" }));
    // an access before the change never counts
    try testing.expectEqualStrings("", try fx.go(0, &.{ ".", "-type", "f", "-used", "-1", "-name", "f_1" }));
}

test "printf and -ls on known files" {
    var fx: Fixture = undefined;
    fx.init();
    defer fx.deinit();
    const win = builtin.os.tag == .windows; // no links, and the mode is the read-only attribute: 666 or 444
    try fx.file("d/f", "hello");
    if (!win) try fx.tmp.dir.symLink(testing.io, "f", "d/lk", .{});
    try fx.times("d/f", 1709212455, 1709212455);
    try fsmode.setPermsAt(testing.io, fx.tmp.dir, "d/f", if (win) 0o444 else 0o640);
    try testing.expectEqualStrings(if (win) "d/f f d 5 444 -r--r--r-- f 0\n" else "d/f f d 5 640 -rw-r----- f 0\n", try fx.go(0, &.{ "d/f", "-printf", "%p %f %h %s %m %M %y %d\\n" }));
    try testing.expectEqualStrings(if (win) "[f|d|5|444|-r--r--r--|f|1]" else "[f|d|5|640|-rw-r-----|f|1]", try fx.go(0, &.{ "d", "-name", "f", "-printf", "[%f|%h|%s|%m|%M|%y|%d]" }));
    if (!win) try testing.expectEqualStrings("lk->f f\n", try fx.go(0, &.{ "d/lk", "-printf", "%f->%l %Y\\n" }));
    try testing.expectEqualStrings("2024-02-29 13:14:15\n", try fx.go(0, &.{ "d/f", "-printf", "%TY-%Tm-%Td %TH:%TM:%.2TS\\n" }));
    // the zone of TZ: 13:14:15 UTC is 08:14:15 in EST5 and 18:44:15 at +0530
    fx.tz = "EST5";
    try testing.expectEqualStrings("2024-02-29 08:14:15 -0500 EST Thu Feb 29 08:14:15 2024\n", try fx.go(0, &.{ "d/f", "-printf", "%TY-%Tm-%Td %TH:%TM:%.2TS %Tz %TZ %Tc\n" }));
    fx.tz = "<+0530>-5:30";
    try testing.expectEqualStrings("2024-02-29 18:44:15 +0530\n", try fx.go(0, &.{ "d/f", "-printf", "%TY-%Tm-%Td %TH:%TM:%.2TS %Tz\n" }));
    try testing.expectEqualStrings("1709212455\n", try fx.go(0, &.{ "d/f", "-printf", "%Ts\n" }));
    // -newermt reads a date without a zone in that zone
    fx.tz = "EST5";
    try testing.expectEqualStrings("", try fx.go(0, &.{ "d/f", "-newermt", "2024-02-29 13:14:14" }));
    try testing.expectEqualStrings("d/f\n", try fx.go(0, &.{ "d/f", "-newermt", "2024-02-29 03:14:14" }));
    fx.tz = "UTC";
    try testing.expectEqualStrings("d/f\n", try fx.go(0, &.{ "d/f", "-newermt", "2024-02-29 13:14:14" }));
    try testing.expectEqualStrings("", try fx.go(0, &.{ "d/f", "-newermt", "2024-02-29 13:14:15" }));
    const ls = try fx.go(0, &.{ "d/f", "-ls" });
    try testing.expect(std.mem.endsWith(u8, ls, "        5 Feb 29  2024 d/f\n"));
    try testing.expect(std.mem.indexOf(u8, ls, if (win) " -r--r--r-- " else " -rw-r----- ") != null);
    if (!win) {
        const ln = try fx.go(0, &.{ "d/lk", "-ls" });
        try testing.expect(std.mem.endsWith(u8, ln, " d/lk -> f\n"));
    }
    // -fprint and -fprintf: files, one writer for one name
    try testing.expectEqualStrings("", try fx.go(0, &.{ "d", "-name", "f", "-fprint", "o1", "-fprintf", "o2", "%f\\n", "-fprint", "o1" }));
    try testing.expectEqualStrings("d/f\nd/f\n", try fx.tmp.dir.readFileAlloc(testing.io, "o1", fx.arena_state.allocator(), .unlimited));
    try testing.expectEqualStrings("f\n", try fx.tmp.dir.readFileAlloc(testing.io, "o2", fx.arena_state.allocator(), .unlimited));
    try testing.expectEqualStrings("d/f\x00", try fx.go(0, &.{ "d/f", "-print0" }));
}

test "exec and execdir through the applets of the table" {
    var fx: Fixture = undefined;
    fx.init();
    defer fx.deinit();
    try tree(&fx);
    try testing.expectEqualStrings("<t/a/b/f>\n<t/a/g.txt>\n<t/c/h.txt>\n<t/top>\n", try fx.go(0, &.{ "t", "-type", "f", "-exec", "echo", "<{}>", ";" }));
    try testing.expectEqualStrings("t/a/b/f t/a/g.txt t/c/h.txt t/top\n", try fx.go(0, &.{ "t", "-type", "f", "-exec", "echo", "{}", "+" }));
    try testing.expectEqualStrings("x t/a/b/f t/a/g.txt t/c/h.txt t/top\n", try fx.go(0, &.{ "t", "-type", "f", "-exec", "echo", "x", "{}", "+" }));
    // a failing command: false for `;`, status 1 for `+`
    try testing.expectEqualStrings("", try fx.go(0, &.{ "t", "-type", "f", "-exec", "cat", "nonexistent", ";", "-print" }));
    _ = try fx.go(1, &.{ "t", "-type", "f", "-exec", "cat", "nonexistent", "{}", "+" });
    // nothing matched: nothing run
    try testing.expectEqualStrings("", try fx.go(0, &.{ "t", "-name", "zzz", "-exec", "echo", "{}", "+" }));
    // the file's contents, through cat
    try testing.expectEqualStrings("hello", try fx.go(0, &.{ "t", "-name", "f", "-exec", "cat", "{}", ";" }));
    // -execdir: in the file's directory, ./name
    try testing.expectEqualStrings("./f\n", try fx.go(0, &.{ "t", "-name", "f", "-execdir", "echo", "{}", ";" }));
    try testing.expectEqualStrings("hello", try fx.go(0, &.{ "t", "-name", "f", "-execdir", "cat", "{}", ";" }));
    try testing.expectEqualStrings("./f\n./g.txt\n", try fx.go(0, &.{ "t/a", "-type", "f", "-execdir", "echo", "{}", "+" }));
    try testing.expectEqualStrings("./f\n./g.txt\n./h.txt\n./top\n", try fx.go(0, &.{ "t", "-type", "f", "-execdir", "echo", "{}", "+" }));
    try testing.expectEqualStrings("./t\n", try fx.go(0, &.{ "t", "-maxdepth", "0", "-execdir", "echo", "{}", ";" }));
    // quit runs what was batched
    try testing.expectEqualStrings("t/a/b/f\n", try fx.go(0, &.{ "t", "-type", "f", "-exec", "echo", "{}", "+", "-quit" }));
}

test "delete" {
    var fx: Fixture = undefined;
    fx.init();
    defer fx.deinit();
    try tree(&fx);
    try testing.expectEqualStrings("", try fx.go(0, &.{ "t/c", "-delete" }));
    try testing.expectError(error.FileNotFound, fx.tmp.dir.statFile(testing.io, "t/c", .{}));
    try testing.expectEqualStrings("", try fx.go(0, &.{ "t", "-name", "*.txt", "-delete" }));
    try testing.expectError(error.FileNotFound, fx.tmp.dir.statFile(testing.io, "t/a/g.txt", .{}));
    // a directory that is not empty cannot go
    _ = try fx.go(1, &.{ "t", "-type", "d", "-delete" });
    try testing.expectEqualStrings("t\nt/a\nt/a/b\nt/a/b/f\nt/top\n", try fx.go(0, &.{"t"}));
    // "." is not deleted, the rest is
    try fx.tmp.dir.createDirPath(testing.io, "w");
    try fx.file("w/x", "");
    const sub = try fx.tmp.dir.openDir(testing.io, "w", .{ .iterate = true });
    defer sub.close(testing.io);
    const r = try runWithTable(fx.arena_state.allocator(), sub, "UTC", &.{ ".", "-delete" });
    try testing.expectEqual(@as(u8, 0), r.status);
    try testing.expectError(error.FileNotFound, fx.tmp.dir.statFile(testing.io, "w/x", .{}));
    _ = try fx.tmp.dir.statFile(testing.io, "w", .{});
}

test "links: -P, -H, -L, loops, broken links, -xtype" {
    if (builtin.os.tag == .windows) return error.SkipZigTest;
    var fx: Fixture = undefined;
    fx.init();
    defer fx.deinit();
    try fx.file("a/b/f", "x");
    try fx.tmp.dir.symLink(testing.io, "a", "lnk", .{});
    try fx.tmp.dir.symLink(testing.io, "nowhere", "dang", .{});
    try fx.tmp.dir.symLink(testing.io, "..", "a/up", .{});
    try testing.expectEqualStrings("lnk\n", try fx.go(0, &.{"lnk"}));
    try testing.expectEqualStrings("lnk\nlnk/b\nlnk/b/f\nlnk/up\n", try fx.go(0, &.{ "-H", "lnk", "-maxdepth", "2" }));
    try testing.expectEqualStrings("lnk\n", try fx.go(0, &.{ "-H", "lnk", "-maxdepth", "0", "-type", "d" }));
    try testing.expectEqualStrings("lnk\n", try fx.go(0, &.{ "-P", "lnk", "-type", "l" }));
    try testing.expectEqualStrings("", try fx.go(0, &.{ "-L", "lnk", "-maxdepth", "0", "-type", "l" }));
    try testing.expectEqualStrings("dang\n", try fx.go(0, &.{ "-L", "dang", "-type", "l" }));
    try testing.expectEqualStrings("dang\n", try fx.go(0, &.{ "dang", "-xtype", "l" }));
    try testing.expectEqualStrings("lnk\n", try fx.go(0, &.{ "lnk", "-xtype", "d" }));
    try testing.expectEqualStrings("lnk\n", try fx.go(0, &.{ "-L", "lnk", "-maxdepth", "0", "-xtype", "l" }));
    // a loop: a/up is the directory that holds a again (a/up/a, a/up/lnk are a): not entered
    try testing.expectEqualStrings("a\na/b\na/b/f\na/up\na/up/dang\n", try fx.go(1, &.{ "-L", "a" }));
    // -follow is -L
    try testing.expectEqualStrings("lnk/b/f\n", try fx.go(1, &.{ "lnk", "-follow", "-type", "f" }));
    try testing.expectEqualStrings("./lnk\n", try fx.go(0, &.{ ".", "-maxdepth", "1", "-lname", "a" }));
}

test "uid, user, group, readable" {
    if (builtin.os.tag == .windows) return error.SkipZigTest;
    var fx: Fixture = undefined;
    fx.init();
    defer fx.deinit();
    try fx.file("f", "x");
    const st = try fsx.stat(testing.io, fx.arena_state.allocator(), fx.tmp.dir, "f", false);
    const a = fx.arena_state.allocator();
    const u = try std.fmt.allocPrint(a, "{d}", .{st.uid});
    const g = try std.fmt.allocPrint(a, "{d}", .{st.gid});
    try testing.expectEqualStrings("./f\n", try fx.go(0, &.{ ".", "-type", "f", "-user", u, "-group", g }));
    try testing.expectEqualStrings("", try fx.go(0, &.{ ".", "-type", "f", "-uid", try std.fmt.allocPrint(a, "+{d}", .{st.uid}) }));
    try testing.expectEqualStrings("./f\n", try fx.go(0, &.{ ".", "-type", "f", "-readable", "-writable" }));
}

test "Windows: -user and -group are numbers, -readable and -writable" {
    if (builtin.os.tag != .windows) return error.SkipZigTest;
    var fx: Fixture = undefined;
    fx.init();
    defer fx.deinit();
    try fx.file("f", "x");
    try testing.expectEqualStrings("./f\n", try fx.go(0, &.{ ".", "-type", "f", "-readable", "-writable" }));
    try fsmode.setPermsAt(testing.io, fx.tmp.dir, "f", 0o444);
    try testing.expectEqualStrings("", try fx.go(0, &.{ ".", "-type", "f", "-writable" }));
    // there is no /etc/passwd: no name is known (status 1, as for any unknown name), a number is all there is
    _ = try fx.go(1, &.{ ".", "-user", "nobody" });
    _ = try fx.go(1, &.{ ".", "-group", "nobody" });
}

test "find's cases" {
    try @import("casetest.zig").runTable(@embedFile("testdata/find.cases"), &run, &test_table);
}

test "find where the reference differs, written by hand" {
    try @import("casetest.zig").runTable(@embedFile("testdata/find_hand.cases"), &run, &test_table);
}
