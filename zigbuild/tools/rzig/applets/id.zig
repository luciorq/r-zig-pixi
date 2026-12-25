//! id and whoami: who the user is.
//!
//! `id [OPTION]... [USER]...` prints the user and group ids: by default
//! `uid=1000(name) gid=1000(name) groups=1000(name),27(sudo)` (with
//! `euid=` and `egid=` when they differ from the real ones). Options: -u
//! (only the user id), -g (only the group id), -G (all group ids), at most
//! one of the three; -n (names, not numbers; needs one of them), -r (the
//! real, not the effective id), -z (NUL ends each entry; needs one of -u,
//! -g, -G), -a (ignored, as GNU), long names --user, --group, --groups,
//! --name, --real, --zero. With USER (a name or a number) the ids are the
//! ones /etc/passwd and /etc/group give. Not supported: -Z (SELinux
//! context) and -p, which exit 2.
//!
//! `whoami` prints the effective user's name; no operands.
//!
//! Unix: the ids are the process's (Linux: system calls; elsewhere libc)
//! and names come from /etc/passwd and /etc/group; an id with no entry is
//! printed as a number, but `-n` of it is an error. macOS's directory
//! service is not consulted: a user missing from /etc/passwd is named from
//! the USER or LOGNAME variable when it is the process's own user, else
//! only a number. Windows has no numeric ids: they are 1000 for the user
//! and the group, the name is USERNAME (`user` when unset), the groups
//! are that one, and no other USER exists.
const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;
const applet = @import("applet.zig");
const opts = @import("opts.zig");

const win = builtin.os.tag == .windows;

const Ids = struct { ruid: u32, euid: u32, rgid: u32, egid: u32, groups: []const u32 };

/// The text of the account databases, for names.
const Db = struct {
    passwd: []const u8 = "",
    group: []const u8 = "",
    /// the process's own user, for a system with no /etc/passwd entry for it
    own_uid: u32 = std.math.maxInt(u32),
    own_name: []const u8 = "",
};

const Entry = struct { name: []const u8, id: u32, gid: u32 };

fn field(line: []const u8, n: usize) ?[]const u8 {
    var it = std.mem.splitScalar(u8, line, ':');
    var i: usize = 0;
    while (it.next()) |f| : (i += 1) if (i == n) return f;
    return null;
}

/// The passwd entry for a name or a uid.
fn passwdEntry(db: Db, by_name: ?[]const u8, by_id: ?u32) ?Entry {
    var lines = std.mem.splitScalar(u8, db.passwd, '\n');
    while (lines.next()) |line| {
        if (line.len == 0 or line[0] == '#') continue;
        const name = field(line, 0) orelse continue;
        const id = std.fmt.parseInt(u32, field(line, 2) orelse continue, 10) catch continue;
        const gid = std.fmt.parseInt(u32, field(line, 3) orelse continue, 10) catch continue;
        if ((by_name != null and std.mem.eql(u8, by_name.?, name)) or (by_id != null and by_id.? == id)) return .{ .name = name, .id = id, .gid = gid };
    }
    if (by_id) |id| if (id == db.own_uid and db.own_name.len > 0) return .{ .name = db.own_name, .id = id, .gid = id };
    return null;
}

fn userName(db: Db, uid: u32) ?[]const u8 {
    return if (passwdEntry(db, null, uid)) |e| e.name else null;
}

fn groupName(db: Db, gid: u32) ?[]const u8 {
    var lines = std.mem.splitScalar(u8, db.group, '\n');
    while (lines.next()) |line| {
        if (line.len == 0 or line[0] == '#') continue;
        const id = std.fmt.parseInt(u32, field(line, 2) orelse continue, 10) catch continue;
        if (id == gid) return field(line, 0);
    }
    return null;
}

/// The supplementary groups `user` is listed in, in file order.
fn groupsOf(arena: std.mem.Allocator, db: Db, user: []const u8, primary: u32) ![]const u32 {
    var out: std.ArrayList(u32) = .empty;
    try out.append(arena, primary);
    var lines = std.mem.splitScalar(u8, db.group, '\n');
    while (lines.next()) |line| {
        if (line.len == 0 or line[0] == '#') continue;
        const id = std.fmt.parseInt(u32, field(line, 2) orelse continue, 10) catch continue;
        const members = field(line, 3) orelse continue;
        var m = std.mem.tokenizeScalar(u8, members, ',');
        while (m.next()) |x| if (std.mem.eql(u8, x, user) and std.mem.indexOfScalar(u32, out.items, id) == null) try out.append(arena, id);
    }
    return out.items;
}

extern "c" fn getgroups(n: c_int, list: ?[*]std.c.gid_t) c_int;

fn processIds(ctx: *applet.Ctx) !Ids {
    if (win) return .{ .ruid = 1000, .euid = 1000, .rgid = 1000, .egid = 1000, .groups = &.{1000} };
    var ids: Ids = undefined;
    var list: std.ArrayList(u32) = .empty;
    if (builtin.os.tag == .linux) {
        const linux = std.os.linux;
        ids = .{ .ruid = linux.getuid(), .euid = linux.geteuid(), .rgid = linux.getgid(), .egid = linux.getegid(), .groups = &.{} };
        const n = linux.getgroups(0, null);
        if (n > 0 and n < 1 << 16) {
            const buf = try ctx.arena.alloc(linux.gid_t, n);
            const got = linux.getgroups(n, buf.ptr);
            if (got <= n) for (buf[0..got]) |g| try list.append(ctx.arena, g);
        }
    } else {
        ids = .{ .ruid = std.c.getuid(), .euid = std.c.geteuid(), .rgid = std.c.getgid(), .egid = std.c.getegid(), .groups = &.{} };
        const n = getgroups(0, null);
        if (n > 0) {
            const buf = try ctx.arena.alloc(std.c.gid_t, @intCast(n));
            const got = getgroups(n, buf.ptr);
            if (got > 0) for (buf[0..@intCast(got)]) |g| try list.append(ctx.arena, g);
        }
    }
    ids.groups = list.items;
    return ids;
}

fn loadDb(ctx: *applet.Ctx, own_uid: u32) Db {
    var db: Db = .{ .own_uid = own_uid };
    if (win) return db;
    db.passwd = ctx.cwd.readFileAlloc(ctx.io, "/etc/passwd", ctx.arena, .limited(1 << 24)) catch "";
    db.group = ctx.cwd.readFileAlloc(ctx.io, "/etc/group", ctx.arena, .limited(1 << 24)) catch "";
    db.own_name = ctx.env.get("USER") orelse ctx.env.get("LOGNAME") orelse "";
    return db;
}

fn winUser(ctx: *applet.Ctx) []const u8 {
    return ctx.env.get("USERNAME") orelse "user";
}

const Flags = struct { user: bool = false, group: bool = false, groups: bool = false, name: bool = false, real: bool = false, zero: bool = false };

/// "N" or "N(name)" for the default format.
fn writeIdName(w: *Io.Writer, db: Db, id: u32, name: ?[]const u8) !void {
    _ = db;
    try w.print("{d}", .{id});
    if (name) |n| try w.print("({s})", .{n});
}

pub fn run(ctx: *applet.Ctx, args: []const []const u8) anyerror!u8 {
    var p: opts.Parser = .{
        .args = args,
        .shorts = "ugGnrzaZ",
        .permute = true,
        .longs = &.{
            .{ .name = "user", .short = 'u' },
            .{ .name = "group", .short = 'g' },
            .{ .name = "groups", .short = 'G' },
            .{ .name = "name", .short = 'n' },
            .{ .name = "real", .short = 'r' },
            .{ .name = "zero", .short = 'z' },
            .{ .name = "context", .short = 'Z' },
        },
    };
    var f: Flags = .{};
    while (p.next(ctx.arena) catch |e| return p.report(ctx, e)) |o| switch (o.short) {
        'u' => f.user = true,
        'g' => f.group = true,
        'G' => f.groups = true,
        'n' => f.name = true,
        'r' => f.real = true,
        'z' => f.zero = true,
        'a' => {},
        else => return ctx.usage("option -Z is not supported", .{}),
    };
    const only = @as(u8, @intFromBool(f.user)) + @intFromBool(f.group) + @intFromBool(f.groups);
    if (only > 1) return ctx.fail("cannot print \"only\" of more than one choice", .{});
    if (only == 0 and (f.name or f.real)) return ctx.fail("printing only names or real IDs requires -u, -g, or -G", .{});
    if (only == 0 and f.zero) return ctx.fail("option --zero not permitted in default format", .{});
    const mine = try processIds(ctx);
    const db = loadDb(ctx, mine.euid);
    const users = p.rest();
    var status: u8 = 0;
    if (users.len == 0) {
        const wname: ?[]const u8 = if (win) winUser(ctx) else null;
        status = try report(ctx, db, mine, null, f, wname);
    } else for (users) |u| {
        if (win) {
            if (!std.ascii.eqlIgnoreCase(u, winUser(ctx))) {
                ctx.warn("'{s}': no such user", .{u});
                status = 1;
                continue;
            }
            status |= try report(ctx, db, mine, null, f, winUser(ctx));
            continue;
        }
        const by_id = std.fmt.parseInt(u32, u, 10) catch null;
        const e = passwdEntry(db, u, by_id) orelse {
            ctx.warn("'{s}': no such user", .{u});
            status = 1;
            continue;
        };
        const ids: Ids = .{ .ruid = e.id, .euid = e.id, .rgid = e.gid, .egid = e.gid, .groups = try groupsOf(ctx.arena, db, e.name, e.gid) };
        status |= try report(ctx, db, ids, e.name, f, null);
    }
    return status;
}

/// One account's output. `user_name` is set for an account looked up by
/// name (its own name is then known); `fixed_name` is Windows's one name.
fn report(ctx: *applet.Ctx, db: Db, ids: Ids, user_name: ?[]const u8, f: Flags, fixed_name: ?[]const u8) !u8 {
    const w = ctx.out;
    const uid = if (f.real) ids.ruid else ids.euid;
    const gid = if (f.real) ids.rgid else ids.egid;
    const uname: ?[]const u8 = fixed_name orelse (if (user_name != null and uid == ids.euid) user_name else userName(db, uid));
    const gname = struct {
        fn of(d: Db, fixed: ?[]const u8, g: u32) ?[]const u8 {
            return fixed orelse groupName(d, g);
        }
    }.of;
    const end: u8 = if (f.zero) 0 else '\n';
    if (f.user or f.group) {
        const id = if (f.user) uid else gid;
        if (f.name) {
            const n = if (f.user) uname else gname(db, fixed_name, gid);
            if (n) |text| {
                try w.writeAll(text);
            } else {
                ctx.warn("cannot find name for {s} ID {d}", .{ if (f.user) "user" else "group", id });
                return 1;
            }
        } else try w.print("{d}", .{id});
        try w.writeByte(end);
        return 0;
    }
    // the group list: the primary group first, the others after it
    var list: std.ArrayList(u32) = .empty;
    try list.append(ctx.arena, if (f.groups) gid else ids.egid);
    for (ids.groups) |g| if (std.mem.indexOfScalar(u32, list.items, g) == null) try list.append(ctx.arena, g);
    if (f.groups) {
        var status: u8 = 0;
        for (list.items, 0..) |g, i| {
            if (i > 0 and !f.zero) try w.writeByte(' ');
            if (f.name) {
                if (gname(db, fixed_name, g)) |n| try w.writeAll(n) else {
                    ctx.warn("cannot find name for group ID {d}", .{g});
                    status = 1;
                    continue;
                }
            } else try w.print("{d}", .{g});
            if (f.zero) try w.writeByte(0);
        }
        if (!f.zero) try w.writeByte('\n');
        return status;
    }
    try w.writeAll("uid=");
    try writeIdName(w, db, ids.ruid, if (fixed_name != null) fixed_name else if (user_name != null) user_name else userName(db, ids.ruid));
    try w.writeAll(" gid=");
    try writeIdName(w, db, ids.rgid, gname(db, fixed_name, ids.rgid));
    if (user_name == null and ids.euid != ids.ruid) {
        try w.writeAll(" euid=");
        try writeIdName(w, db, ids.euid, userName(db, ids.euid));
    }
    if (user_name == null and ids.egid != ids.rgid) {
        try w.writeAll(" egid=");
        try writeIdName(w, db, ids.egid, gname(db, fixed_name, ids.egid));
    }
    try w.writeAll(" groups=");
    for (list.items, 0..) |g, i| {
        if (i > 0) try w.writeByte(',');
        try writeIdName(w, db, g, gname(db, fixed_name, g));
    }
    try w.writeByte('\n');
    return 0;
}

pub fn runWhoami(ctx: *applet.Ctx, args: []const []const u8) anyerror!u8 {
    var p: opts.Parser = .{ .args = args };
    while (p.next(ctx.arena) catch |e| return p.report(ctx, e)) |_| {}
    if (p.rest().len > 0) return ctx.fail("extra operand '{s}'", .{p.rest()[0]});
    if (win) {
        try ctx.out.print("{s}\n", .{winUser(ctx)});
        return 0;
    }
    const ids = try processIds(ctx);
    const db = loadDb(ctx, ids.euid);
    const name = userName(db, ids.euid) orelse return ctx.fail("cannot find name for user ID {d}", .{ids.euid});
    try ctx.out.print("{s}\n", .{name});
    return 0;
}

const misctest = @import("misctest.zig");

const test_passwd = "root:x:0:0:root:/root:/bin/bash\nalice:x:1000:1000:Alice:/home/alice:/bin/sh\n# comment\nbob:x:1001:1001::/home/bob:/bin/sh\n";
const test_group = "root:x:0:\nalice:x:1000:\nstaff:x:50:alice,bob\ndocker:x:999:bob,alice\n";

test "account lookups" {
    const t = std.testing;
    const db: Db = .{ .passwd = test_passwd, .group = test_group };
    try t.expectEqualStrings("alice", userName(db, 1000).?);
    try t.expect(userName(db, 5) == null);
    try t.expectEqualStrings("docker", groupName(db, 999).?);
    try t.expect(groupName(db, 7) == null);
    const e = passwdEntry(db, "bob", null).?;
    try t.expectEqual(@as(u32, 1001), e.id);
    try t.expectEqual(@as(u32, 1001), passwdEntry(db, null, 1001).?.gid);
    var arena_state: std.heap.ArenaAllocator = .init(t.allocator);
    defer arena_state.deinit();
    const gs = try groupsOf(arena_state.allocator(), db, "alice", 1000);
    try t.expectEqualSlices(u32, &.{ 1000, 50, 999 }, gs);
}

test "the process's own user: -u, -g, -G, names" {
    if (win) return error.SkipZigTest;
    const t = std.testing;
    var f: misctest.Fixture = undefined;
    f.init("");
    defer f.deinit();
    try t.expectEqual(@as(u8, 0), try f.run(&run, &.{"-u"}));
    const uid = try std.fmt.parseInt(u32, std.mem.trimEnd(u8, f.stdout(), "\n"), 10);
    f.out.clearRetainingCapacity();
    try t.expectEqual(@as(u8, 0), try f.run(&run, &.{ "-u", "-r" }));
    const ruid = try std.fmt.parseInt(u32, std.mem.trimEnd(u8, f.stdout(), "\n"), 10);
    try t.expectEqual(uid, ruid);
    f.out.clearRetainingCapacity();
    // the default line starts with uid=NUMBER and has gid= and groups=
    try t.expectEqual(@as(u8, 0), try f.run(&run, &.{}));
    const line = f.stdout();
    const want = try std.fmt.allocPrint(f.ctx.arena, "uid={d}", .{ruid});
    try t.expect(std.mem.startsWith(u8, line, want));
    try t.expect(std.mem.indexOf(u8, line, " gid=") != null);
    try t.expect(std.mem.indexOf(u8, line, " groups=") != null);
    f.out.clearRetainingCapacity();
    try t.expectEqual(@as(u8, 0), try f.run(&run, &.{"-G"}));
    const g1 = f.stdout();
    f.out.clearRetainingCapacity();
    try t.expectEqual(@as(u8, 0), try f.run(&run, &.{"-g"}));
    try t.expect(std.mem.startsWith(u8, g1, std.mem.trimEnd(u8, f.stdout(), "\n")));
}

test "root, when /etc/passwd has it" {
    if (win) return error.SkipZigTest;
    const t = std.testing;
    var f: misctest.Fixture = undefined;
    f.init("");
    defer f.deinit();
    const text = f.ctx.cwd.readFileAlloc(f.ctx.io, "/etc/passwd", f.ctx.arena, .limited(1 << 20)) catch return error.SkipZigTest;
    if (!std.mem.startsWith(u8, text, "root:x:0:0:")) return error.SkipZigTest;
    try t.expectEqual(@as(u8, 0), try f.run(&run, &.{ "-u", "root" }));
    try t.expectEqualStrings("0\n", f.stdout());
    f.out.clearRetainingCapacity();
    try t.expectEqual(@as(u8, 0), try f.run(&run, &.{ "-un", "0" }));
    try t.expectEqualStrings("root\n", f.stdout());
    f.out.clearRetainingCapacity();
    try t.expectEqual(@as(u8, 0), try f.run(&run, &.{"root"}));
    try t.expect(std.mem.startsWith(u8, f.stdout(), "uid=0(root) gid=0("));
    f.out.clearRetainingCapacity();
    try t.expectEqual(@as(u8, 1), try f.run(&run, &.{ "-u", "root", "no-such-user-rzig" }));
    try t.expectEqualStrings("0\n", f.stdout());
}

test "-z ends each entry with NUL" {
    if (win) return error.SkipZigTest;
    const t = std.testing;
    var f: misctest.Fixture = undefined;
    f.init("");
    defer f.deinit();
    try t.expectEqual(@as(u8, 0), try f.run(&run, &.{"-zG"}));
    const s = f.stdout();
    try t.expect(s.len > 1 and s[s.len - 1] == 0);
    try t.expect(std.mem.indexOfScalar(u8, s, ' ') == null);
    try t.expect(std.mem.indexOfScalar(u8, s, '\n') == null);
}

test "whoami prints the name id -un prints" {
    if (win) return error.SkipZigTest;
    const t = std.testing;
    var f: misctest.Fixture = undefined;
    f.init("");
    defer f.deinit();
    const st = try f.run(&runWhoami, &.{});
    var g: misctest.Fixture = undefined;
    g.init("");
    defer g.deinit();
    const st_id = try g.run(&run, &.{"-un"});
    try t.expectEqual(st_id, st);
    try t.expectEqualStrings(g.stdout(), f.stdout());
}

test "Windows answers" {
    if (!win) return error.SkipZigTest;
    const t = std.testing;
    var f: misctest.Fixture = undefined;
    f.init("");
    defer f.deinit();
    try f.env.put("USERNAME", "Ann");
    try t.expectEqual(@as(u8, 0), try f.run(&runWhoami, &.{}));
    try t.expectEqualStrings("Ann\n", f.stdout());
    f.out.clearRetainingCapacity();
    try t.expectEqual(@as(u8, 0), try f.run(&run, &.{}));
    try t.expectEqualStrings("uid=1000(Ann) gid=1000(Ann) groups=1000(Ann)\n", f.stdout());
    f.out.clearRetainingCapacity();
    try t.expectEqual(@as(u8, 0), try f.run(&run, &.{ "-u", "-n" }));
    try t.expectEqualStrings("Ann\n", f.stdout());
}

test "id's cases" {
    try @import("casetest.zig").run(@embedFile("testdata/id.cases"), &run);
}

test "whoami's cases" {
    try @import("casetest.zig").run(@embedFile("testdata/whoami.cases"), &runWhoami);
}
