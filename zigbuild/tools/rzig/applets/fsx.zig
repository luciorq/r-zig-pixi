//! fsx: what ls, stat and du share, kept out of the applets so that each
//! says only what it does.
//!
//!  * `Info` and `stat`: the metadata of a file, with what std's `Stat`
//!    leaves out (owner, group, blocks, device). On linux it is the
//!    statx system call, on the other POSIX systems fstatat; on Windows
//!    (and WASI) std's own stat, with owner and group 0 and blocks
//!    worked out from the size, as there is no such thing there.
//!  * `Names`: user and group names from /etc/passwd and /etc/group,
//!    looked up through the context's directory; nothing on Windows.
//!  * `modeString`: "-rwxr-xr-x" as ls and stat print it.
//!  * `civil`: seconds since 1970 as a calendar date and time of day. UTC
//!    only: there is no time zone database here, so TZ is not read.
const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;
const Allocator = std.mem.Allocator;
const applet = @import("applet.zig");
const fsmode = @import("fsmode.zig");

pub const Ts = struct {
    sec: i64 = 0,
    nsec: u32 = 0,
};

pub const Info = struct {
    dev: u64 = 0,
    ino: u64 = 0,
    /// The whole st_mode: file type bits and permission bits.
    mode: u32 = 0,
    nlink: u64 = 1,
    uid: u32 = 0,
    gid: u32 = 0,
    rdev: u64 = 0,
    size: u64 = 0,
    /// In units of 512 bytes, as st_blocks.
    blocks: u64 = 0,
    blksize: u32 = 4096,
    atime: Ts = .{},
    mtime: Ts = .{},
    ctime: Ts = .{},
    /// The time the file was made, when the system says.
    btime: ?Ts = null,
    kind: Io.File.Kind = .unknown,

    pub fn isDir(i: Info) bool {
        return i.kind == .directory;
    }
    pub fn isLink(i: Info) bool {
        return i.kind == .sym_link;
    }
};

// the file type bits, the same everywhere
pub const S_IFMT: u32 = 0o170000;
pub const S_IFDIR: u32 = 0o040000;
pub const S_IFCHR: u32 = 0o020000;
pub const S_IFBLK: u32 = 0o060000;
pub const S_IFREG: u32 = 0o100000;
pub const S_IFIFO: u32 = 0o010000;
pub const S_IFLNK: u32 = 0o120000;
pub const S_IFSOCK: u32 = 0o140000;

pub fn kindOfMode(mode: u32) Io.File.Kind {
    return switch (mode & S_IFMT) {
        S_IFDIR => .directory,
        S_IFCHR => .character_device,
        S_IFBLK => .block_device,
        S_IFREG => .file,
        S_IFIFO => .named_pipe,
        S_IFLNK => .sym_link,
        S_IFSOCK => .unix_domain_socket,
        else => .unknown,
    };
}

fn typeBits(kind: Io.File.Kind) u32 {
    return switch (kind) {
        .directory => S_IFDIR,
        .character_device => S_IFCHR,
        .block_device => S_IFBLK,
        .file => S_IFREG,
        .named_pipe => S_IFIFO,
        .sym_link => S_IFLNK,
        .unix_domain_socket => S_IFSOCK,
        else => 0,
    };
}

fn unsignedBits(x: anytype) u64 {
    const T = @TypeOf(x);
    const U = @Int(.unsigned, @bitSizeOf(T));
    return @as(U, @bitCast(x));
}

fn tsOf(t: anytype) Ts {
    return .{ .sec = @intCast(t.sec), .nsec = @intCast(t.nsec) };
}

/// The metadata of `path` (relative to `dir`, or absolute), through a
/// final symbolic link only when `follow`.
pub fn stat(io: Io, arena: Allocator, dir: Io.Dir, path: []const u8, follow: bool) !Info {
    if (path.len == 0) return error.FileNotFound; // Windows' calls take "" as the current directory
    switch (builtin.os.tag) {
        .linux => {
            const linux = std.os.linux;
            const z = try arena.dupeSentinel(u8, path, 0);
            defer arena.free(z);
            var stx = std.mem.zeroes(linux.Statx);
            const flags: u32 = linux.AT.NO_AUTOMOUNT | @as(u32, if (follow) 0 else linux.AT.SYMLINK_NOFOLLOW);
            const want: linux.STATX = .{ .TYPE = true, .MODE = true, .NLINK = true, .UID = true, .GID = true, .ATIME = true, .MTIME = true, .CTIME = true, .INO = true, .SIZE = true, .BLOCKS = true, .BTIME = true };
            while (true) {
                switch (linux.errno(linux.statx(dir.handle, z, flags, want, &stx))) {
                    .SUCCESS => break,
                    .INTR => continue,
                    .ACCES => return error.AccessDenied,
                    .LOOP => return error.SymLinkLoop,
                    .NOENT => return error.FileNotFound,
                    .NOTDIR => return error.NotDir,
                    .NAMETOOLONG => return error.NameTooLong,
                    .NOMEM => return error.SystemResources,
                    else => return error.Unexpected,
                }
            }
            const mj: u64 = stx.dev_major;
            const mn: u64 = stx.dev_minor;
            const rmj: u64 = stx.rdev_major;
            const rmn: u64 = stx.rdev_minor;
            return .{
                .dev = ((mj & 0xfffff000) << 32) | ((mj & 0xfff) << 8) | ((mn & 0xffffff00) << 12) | (mn & 0xff),
                .ino = stx.ino,
                .mode = stx.mode,
                .nlink = stx.nlink,
                .uid = stx.uid,
                .gid = stx.gid,
                .rdev = ((rmj & 0xfffff000) << 32) | ((rmj & 0xfff) << 8) | ((rmn & 0xffffff00) << 12) | (rmn & 0xff),
                .size = stx.size,
                .blocks = stx.blocks,
                .blksize = stx.blksize,
                .atime = tsOf(stx.atime),
                .mtime = tsOf(stx.mtime),
                .ctime = tsOf(stx.ctime),
                .btime = if (stx.mask.BTIME) tsOf(stx.btime) else null,
                .kind = kindOfMode(stx.mode),
            };
        },
        .windows, .wasi, .freestanding, .other => {
            // Windows: /dev/null is the NUL device, a character device that std's
            // stat cannot look at: it is told what it is
            if (builtin.os.tag == .windows and std.mem.eql(u8, path, "/dev/null"))
                return .{ .mode = S_IFCHR | 0o666, .kind = .character_device };
            const named = path;
            const st = try dir.statFile(io, named, .{ .follow_symlinks = follow });
            const ns = struct {
                fn ts(t: Io.Timestamp) Ts {
                    const s = @divFloor(t.nanoseconds, std.time.ns_per_s);
                    return .{ .sec = @intCast(s), .nsec = @intCast(@mod(t.nanoseconds, std.time.ns_per_s)) };
                }
            };
            var mode: u32 = typeBits(st.kind);
            // Windows: the read-only attribute is the only mode there is (std's stat does not read it: GetFileAttributesW)
            if (builtin.os.tag == .windows) {
                const ro = if (fsmode.winAttrs(io, arena, dir, named)) |a| a & 1 != 0 else |_| false;
                mode |= if (st.kind == .directory) (if (ro) @as(u32, 0o555) else 0o777) else (if (ro) @as(u32, 0o444) else 0o666);
            } else mode |= @as(u32, @intCast(st.permissions.toMode())) & 0o7777;
            return .{
                .ino = unsignedBits(st.inode),
                .mode = mode,
                .nlink = st.nlink,
                .size = st.size,
                .blocks = (st.size + 4095) / 4096 * 8,
                .blksize = 4096,
                .atime = if (st.atime) |a| ns.ts(a) else ns.ts(st.mtime),
                .mtime = ns.ts(st.mtime),
                .ctime = ns.ts(st.ctime),
                .kind = st.kind,
            };
        },
        else => {
            const posix = std.posix;
            const z = try arena.dupeSentinel(u8, path, 0);
            defer arena.free(z);
            const sym = if (posix.lfs64_abi) posix.system.fstatat64 else posix.system.fstatat;
            const flags: u32 = if (follow) 0 else posix.AT.SYMLINK_NOFOLLOW;
            var st = std.mem.zeroes(posix.Stat);
            while (true) {
                switch (posix.errno(sym(dir.handle, z, &st, flags))) {
                    .SUCCESS => break,
                    .INTR => continue,
                    .ACCES => return error.AccessDenied,
                    .LOOP => return error.SymLinkLoop,
                    .NOENT => return error.FileNotFound,
                    .NOTDIR => return error.NotDir,
                    .NAMETOOLONG => return error.NameTooLong,
                    .NOMEM => return error.SystemResources,
                    else => return error.Unexpected,
                }
            }
            const mode: u32 = @intCast(unsignedBits(st.mode));
            return .{
                .dev = unsignedBits(st.dev),
                .ino = unsignedBits(st.ino),
                .mode = mode,
                .nlink = unsignedBits(st.nlink),
                .uid = @intCast(unsignedBits(st.uid)),
                .gid = @intCast(unsignedBits(st.gid)),
                .rdev = unsignedBits(st.rdev),
                .size = @intCast(@max(st.size, 0)),
                .blocks = @intCast(@max(st.blocks, 0)),
                .blksize = @intCast(@max(st.blksize, 0)),
                .atime = tsOf(st.atime()),
                .mtime = tsOf(st.mtime()),
                .ctime = tsOf(st.ctime()),
                .kind = kindOfMode(mode),
            };
        },
    }
}

/// The major and minor numbers of a device number as `stat` made it (the
/// encoding of linux's glibc on linux, of the BSDs and macOS elsewhere).
pub fn devMajor(dev: u64) u64 {
    return switch (builtin.os.tag) {
        .linux => ((dev >> 32) & 0xfffff000) | ((dev >> 8) & 0xfff),
        .windows, .wasi => 0,
        else => (dev >> 24) & 0xff,
    };
}

pub fn devMinor(dev: u64) u64 {
    return switch (builtin.os.tag) {
        .linux => ((dev >> 12) & 0xffffff00) | (dev & 0xff),
        .windows, .wasi => 0,
        else => dev & 0xffffff,
    };
}

/// `bytes` as 4.0K, 12K, 2.4M ...: the largest unit that fits, one decimal
/// below 10 and none above, always rounded up (never shown as less than it is).
pub fn human(buf: []u8, bytes: u128, base: u64) []const u8 {
    const suffix_bin = "KMGTPEZY";
    const suffix_si = "kMGTPEZY";
    const suffixes = if (base == 1024) suffix_bin else suffix_si;
    var p: usize = 0;
    var unit: u128 = 1;
    while (p < 8 and bytes >= unit * base) : (p += 1) unit *= base;
    if (p == 0) return std.fmt.bufPrint(buf, "{d}", .{bytes}) catch unreachable;
    while (true) {
        const tenths = (bytes * 10 + unit - 1) / unit;
        if (tenths < 100) return std.fmt.bufPrint(buf, "{d}.{d}{c}", .{ tenths / 10, tenths % 10, suffixes[p - 1] }) catch unreachable;
        const whole = (bytes + unit - 1) / unit;
        if (whole >= base and p < 8) {
            p += 1;
            unit *= base;
            continue;
        }
        return std.fmt.bufPrint(buf, "{d}{c}", .{ whole, suffixes[p - 1] }) catch unreachable;
    }
}

/// "-rwxr-xr-x": the type letter and nine permission characters of a
/// mode, with s/S, t/T for the set-id and sticky bits.
pub fn modeString(mode: u32) [10]u8 {
    var s: [10]u8 = undefined;
    s[0] = switch (mode & S_IFMT) {
        S_IFDIR => 'd',
        S_IFCHR => 'c',
        S_IFBLK => 'b',
        S_IFIFO => 'p',
        S_IFLNK => 'l',
        S_IFSOCK => 's',
        S_IFREG => '-',
        else => '?',
    };
    const rwx = "rwxrwxrwx";
    for (0..9) |i| {
        const bit: u32 = @as(u32, 0o400) >> @intCast(i);
        s[1 + i] = if (mode & bit != 0) rwx[i] else '-';
    }
    if (mode & 0o4000 != 0) s[3] = if (mode & 0o100 != 0) 's' else 'S';
    if (mode & 0o2000 != 0) s[6] = if (mode & 0o010 != 0) 's' else 'S';
    if (mode & 0o1000 != 0) s[9] = if (mode & 0o001 != 0) 't' else 'T';
    return s;
}

pub const Civil = struct {
    year: i64,
    /// 1 to 12
    month: u8,
    day: u8,
    hour: u8,
    min: u8,
    sec: u8,
    /// 0 is Sunday
    wday: u8,
};

pub fn civil(t: i64) Civil {
    const days = @divFloor(t, 86400);
    const rem: u32 = @intCast(@mod(t, 86400));
    const z = days + 719468;
    const era = @divFloor(z, 146097);
    const doe = z - era * 146097;
    const yoe = @divFloor(doe - @divFloor(doe, 1460) + @divFloor(doe, 36524) - @divFloor(doe, 146096), 365);
    const doy = doe - (365 * yoe + @divFloor(yoe, 4) - @divFloor(yoe, 100));
    const mp = @divFloor(5 * doy + 2, 153);
    const d = doy - @divFloor(153 * mp + 2, 5) + 1;
    const m = if (mp < 10) mp + 3 else mp - 9;
    return .{
        .year = yoe + era * 400 + @as(i64, if (m <= 2) 1 else 0),
        .month = @intCast(m),
        .day = @intCast(d),
        .hour = @intCast(rem / 3600),
        .min = @intCast(rem % 3600 / 60),
        .sec = @intCast(rem % 60),
        .wday = @intCast(@mod(days + 4, 7)),
    };
}

pub const month_names = [12][]const u8{ "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec" };

/// User and group names by number, read once from /etc/passwd and
/// /etc/group (the files are opened through `cwd`, by absolute path).
pub const Names = struct {
    passwd: ?[]const u8 = null,
    group: ?[]const u8 = null,
    loaded: bool = false,

    fn load(n: *Names, ctx: *applet.Ctx) void {
        if (n.loaded) return;
        n.loaded = true;
        if (builtin.os.tag == .windows or builtin.os.tag == .wasi) return;
        n.passwd = ctx.cwd.readFileAlloc(ctx.io, "/etc/passwd", ctx.arena, .limited(16 << 20)) catch null;
        n.group = ctx.cwd.readFileAlloc(ctx.io, "/etc/group", ctx.arena, .limited(16 << 20)) catch null;
    }

    /// The name of user `uid`, or null when no file names it.
    pub fn user(n: *Names, ctx: *applet.Ctx, uid: u32) ?[]const u8 {
        n.load(ctx);
        if (n.passwd) |t| if (lookup(t, uid)) |name| return name;
        return fsmode.osUserName(ctx.arena, uid);
    }

    pub fn groupName(n: *Names, ctx: *applet.Ctx, gid: u32) ?[]const u8 {
        n.load(ctx);
        if (n.group) |t| if (lookup(t, gid)) |name| return name;
        return fsmode.osGroupName(ctx.arena, gid);
    }

    /// The first line `name:x:ID:...` whose ID is `id`.
    fn lookup(text: []const u8, id: u32) ?[]const u8 {
        var lines = std.mem.splitScalar(u8, text, '\n');
        while (lines.next()) |line| {
            var f = std.mem.splitScalar(u8, line, ':');
            const name = f.next() orelse continue;
            _ = f.next() orelse continue;
            const num = f.next() orelse continue;
            if (name.len == 0 or name[0] == '#') continue;
            const v = std.fmt.parseInt(u32, num, 10) catch continue;
            if (v == id) return name;
        }
        return null;
    }
};

test "modeString" {
    const t = std.testing;
    try t.expectEqualStrings("-rwxr-xr-x", &modeString(S_IFREG | 0o755));
    try t.expectEqualStrings("drwx------", &modeString(S_IFDIR | 0o700));
    try t.expectEqualStrings("lrwxrwxrwx", &modeString(S_IFLNK | 0o777));
    try t.expectEqualStrings("-rwsr-xr-x", &modeString(S_IFREG | 0o4755));
    try t.expectEqualStrings("-rwSr--r--", &modeString(S_IFREG | 0o4644));
    try t.expectEqualStrings("-rwxr-sr-x", &modeString(S_IFREG | 0o2755));
    try t.expectEqualStrings("-rw-r-Sr--", &modeString(S_IFREG | 0o2644));
    try t.expectEqualStrings("drwxrwxrwt", &modeString(S_IFDIR | 0o1777));
    try t.expectEqualStrings("drwxr-xr-T", &modeString(S_IFDIR | 0o1754));
    try t.expectEqualStrings("crw-rw----", &modeString(S_IFCHR | 0o660));
    try t.expectEqualStrings("brw-------", &modeString(S_IFBLK | 0o600));
    try t.expectEqualStrings("prw-------", &modeString(S_IFIFO | 0o600));
    try t.expectEqualStrings("srwx------", &modeString(S_IFSOCK | 0o700));
    try t.expectEqualStrings("----------", &modeString(S_IFREG));
}

test "human" {
    var buf: [32]u8 = undefined;
    try std.testing.expectEqualStrings("0", human(&buf, 0, 1024));
    try std.testing.expectEqualStrings("512", human(&buf, 512, 1024));
    try std.testing.expectEqualStrings("1023", human(&buf, 1023, 1024));
    try std.testing.expectEqualStrings("1.0K", human(&buf, 1024, 1024));
    try std.testing.expectEqualStrings("1.1K", human(&buf, 1025, 1024));
    try std.testing.expectEqualStrings("4.0K", human(&buf, 4096, 1024));
    try std.testing.expectEqualStrings("9.9K", human(&buf, 10137, 1024));
    try std.testing.expectEqualStrings("10K", human(&buf, 10138, 1024));
    try std.testing.expectEqualStrings("12K", human(&buf, 12288, 1024));
    try std.testing.expectEqualStrings("13K", human(&buf, 12289, 1024));
    try std.testing.expectEqualStrings("1000K", human(&buf, 1024000, 1024));
    try std.testing.expectEqualStrings("1.0M", human(&buf, 1048576 - 1, 1024));
    try std.testing.expectEqualStrings("2.4M", human(&buf, 2502656, 1024));
    try std.testing.expectEqualStrings("1.0G", human(&buf, 1 << 30, 1024));
    try std.testing.expectEqualStrings("1.0k", human(&buf, 1000, 1000));
    try std.testing.expectEqualStrings("999", human(&buf, 999, 1000));
    try std.testing.expectEqualStrings("2.6M", human(&buf, 2502656, 1000));
    try std.testing.expectEqualStrings("1.0M", human(&buf, 999001, 1000));
    try std.testing.expectEqualStrings("8.2k", human(&buf, 8192, 1000));
}

test "devMajor, devMinor" {
    if (builtin.os.tag != .linux) return;
    // makedev(8, 1) and makedev(259, 70000) as glibc builds them
    try std.testing.expectEqual(@as(u64, 8), devMajor(8 << 8 | 1));
    try std.testing.expectEqual(@as(u64, 1), devMinor(8 << 8 | 1));
    const big: u64 = ((259 & 0xfffff000) << 32) | ((259 & 0xfff) << 8) | ((70000 & 0xffffff00) << 12) | (70000 & 0xff);
    try std.testing.expectEqual(@as(u64, 259), devMajor(big));
    try std.testing.expectEqual(@as(u64, 70000), devMinor(big));
}

test "civil" {
    const t = std.testing;
    const c0 = civil(0);
    try t.expectEqual(@as(i64, 1970), c0.year);
    try t.expectEqual(@as(u8, 1), c0.month);
    try t.expectEqual(@as(u8, 1), c0.day);
    try t.expectEqual(@as(u8, 4), c0.wday);
    // 2024-02-29 13:14:15 UTC was a Thursday
    const c = civil(1709212455);
    try t.expectEqual(@as(i64, 2024), c.year);
    try t.expectEqual(@as(u8, 2), c.month);
    try t.expectEqual(@as(u8, 29), c.day);
    try t.expectEqual(@as(u8, 13), c.hour);
    try t.expectEqual(@as(u8, 14), c.min);
    try t.expectEqual(@as(u8, 15), c.sec);
    try t.expectEqual(@as(u8, 4), c.wday);
    // before 1970: 1969-12-31 23:59:59, a Wednesday
    const b = civil(-1);
    try t.expectEqual(@as(i64, 1969), b.year);
    try t.expectEqual(@as(u8, 12), b.month);
    try t.expectEqual(@as(u8, 31), b.day);
    try t.expectEqual(@as(u8, 23), b.hour);
    try t.expectEqual(@as(u8, 59), b.sec);
    try t.expectEqual(@as(u8, 3), b.wday);
    // 2000-03-01 00:00:00 (after a leap day of a century year)
    const d = civil(951868800);
    try t.expectEqual(@as(i64, 2000), d.year);
    try t.expectEqual(@as(u8, 3), d.month);
    try t.expectEqual(@as(u8, 1), d.day);
    try t.expectEqual(@as(u8, 3), d.wday);
}

test "names lookup" {
    const t = std.testing;
    const text = "root:x:0:0:root:/root:/bin/sh\n# c\n:x:5:\nbad\nluc:x:1000:1000::/home/luc:/bin/sh\nluc2:x:1000:1000::/h:/bin/sh\n";
    try t.expectEqualStrings("root", Names.lookup(text, 0).?);
    try t.expectEqualStrings("luc", Names.lookup(text, 1000).?);
    try t.expect(Names.lookup(text, 5) == null);
    try t.expect(Names.lookup(text, 77) == null);
}

test "stat of a file, a directory and a link" {
    const io = std.testing.io;
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(io, .{ .sub_path = "f", .data = "hello" });
    try tmp.dir.createDir(io, "d", .default_dir);
    const f = try stat(io, arena, tmp.dir, "f", true);
    try std.testing.expectEqual(@as(u64, 5), f.size);
    try std.testing.expect(f.kind == .file);
    try std.testing.expect(f.mode & S_IFMT == S_IFREG or builtin.os.tag == .windows);
    try std.testing.expect(f.blocks >= 1);
    try std.testing.expect((try stat(io, arena, tmp.dir, "d", true)).isDir());
    try std.testing.expectError(error.FileNotFound, stat(io, arena, tmp.dir, "nope", true));
    if (builtin.os.tag == .windows) return;
    try tmp.dir.symLink(io, "f", "l", .{});
    const l = try stat(io, arena, tmp.dir, "l", false);
    try std.testing.expect(l.isLink());
    try std.testing.expectEqual(@as(u64, 1), l.size);
    const lf = try stat(io, arena, tmp.dir, "l", true);
    try std.testing.expect(lf.kind == .file);
    try std.testing.expectEqual(f.ino, lf.ino);
}

// ---- vectors from the reference tools (date, stat, du, awk, python), second pass

test "civil: dates from date -u -d @T" {
    const V = struct { t: i64, y: i64, mo: u8, d: u8, h: u8, mi: u8, s: u8, wd: u8 };
    const v = [_]V{
        .{ .t = 0, .y = 1970, .mo = 1, .d = 1, .h = 0, .mi = 0, .s = 0, .wd = 4 },
        .{ .t = 1, .y = 1970, .mo = 1, .d = 1, .h = 0, .mi = 0, .s = 1, .wd = 4 },
        .{ .t = 59, .y = 1970, .mo = 1, .d = 1, .h = 0, .mi = 0, .s = 59, .wd = 4 },
        .{ .t = 60, .y = 1970, .mo = 1, .d = 1, .h = 0, .mi = 1, .s = 0, .wd = 4 },
        .{ .t = 3599, .y = 1970, .mo = 1, .d = 1, .h = 0, .mi = 59, .s = 59, .wd = 4 },
        .{ .t = 3600, .y = 1970, .mo = 1, .d = 1, .h = 1, .mi = 0, .s = 0, .wd = 4 },
        .{ .t = 86399, .y = 1970, .mo = 1, .d = 1, .h = 23, .mi = 59, .s = 59, .wd = 4 },
        .{ .t = 86400, .y = 1970, .mo = 1, .d = 2, .h = 0, .mi = 0, .s = 0, .wd = 5 },
        .{ .t = 951782400, .y = 2000, .mo = 2, .d = 29, .h = 0, .mi = 0, .s = 0, .wd = 2 },
        .{ .t = 951868800, .y = 2000, .mo = 3, .d = 1, .h = 0, .mi = 0, .s = 0, .wd = 3 },
        .{ .t = 951782399, .y = 2000, .mo = 2, .d = 28, .h = 23, .mi = 59, .s = 59, .wd = 1 },
        .{ .t = 1078012800, .y = 2004, .mo = 2, .d = 29, .h = 0, .mi = 0, .s = 0, .wd = 0 },
        .{ .t = 1078099200, .y = 2004, .mo = 3, .d = 1, .h = 0, .mi = 0, .s = 0, .wd = 1 },
        .{ .t = 1709164800, .y = 2024, .mo = 2, .d = 29, .h = 0, .mi = 0, .s = 0, .wd = 4 },
        .{ .t = 1709212455, .y = 2024, .mo = 2, .d = 29, .h = 13, .mi = 14, .s = 15, .wd = 4 },
        .{ .t = 1709251199, .y = 2024, .mo = 2, .d = 29, .h = 23, .mi = 59, .s = 59, .wd = 4 },
        .{ .t = 1709251200, .y = 2024, .mo = 3, .d = 1, .h = 0, .mi = 0, .s = 0, .wd = 5 },
        .{ .t = 4107542400, .y = 2100, .mo = 3, .d = 1, .h = 0, .mi = 0, .s = 0, .wd = 1 },
        .{ .t = 4107628800, .y = 2100, .mo = 3, .d = 2, .h = 0, .mi = 0, .s = 0, .wd = 2 },
        .{ .t = -1, .y = 1969, .mo = 12, .d = 31, .h = 23, .mi = 59, .s = 59, .wd = 3 },
        .{ .t = -86400, .y = 1969, .mo = 12, .d = 31, .h = 0, .mi = 0, .s = 0, .wd = 3 },
        .{ .t = -86401, .y = 1969, .mo = 12, .d = 30, .h = 23, .mi = 59, .s = 59, .wd = 2 },
        .{ .t = -2208988800, .y = 1900, .mo = 1, .d = 1, .h = 0, .mi = 0, .s = 0, .wd = 1 },
        .{ .t = -2209075200, .y = 1899, .mo = 12, .d = 31, .h = 0, .mi = 0, .s = 0, .wd = 0 },
        .{ .t = -62135596800, .y = 1, .mo = 1, .d = 1, .h = 0, .mi = 0, .s = 0, .wd = 1 },
        .{ .t = -5000000000, .y = 1811, .mo = 7, .d = 23, .h = 15, .mi = 6, .s = 40, .wd = 2 },
        .{ .t = -1000000000, .y = 1938, .mo = 4, .d = 24, .h = 22, .mi = 13, .s = 20, .wd = 0 },
        .{ .t = -315619200, .y = 1960, .mo = 1, .d = 1, .h = 0, .mi = 0, .s = 0, .wd = 5 },
        .{ .t = -315532800, .y = 1960, .mo = 1, .d = 2, .h = 0, .mi = 0, .s = 0, .wd = 6 },
        .{ .t = -315705600, .y = 1959, .mo = 12, .d = 31, .h = 0, .mi = 0, .s = 0, .wd = 4 },
        .{ .t = 1000000000, .y = 2001, .mo = 9, .d = 9, .h = 1, .mi = 46, .s = 40, .wd = 0 },
        .{ .t = 1234567890, .y = 2009, .mo = 2, .d = 13, .h = 23, .mi = 31, .s = 30, .wd = 5 },
        .{ .t = 1500000000, .y = 2017, .mo = 7, .d = 14, .h = 2, .mi = 40, .s = 0, .wd = 5 },
        .{ .t = 1700000000, .y = 2023, .mo = 11, .d = 14, .h = 22, .mi = 13, .s = 20, .wd = 2 },
        .{ .t = 2000000000, .y = 2033, .mo = 5, .d = 18, .h = 3, .mi = 33, .s = 20, .wd = 3 },
        .{ .t = 2147483647, .y = 2038, .mo = 1, .d = 19, .h = 3, .mi = 14, .s = 7, .wd = 2 },
        .{ .t = 2147483648, .y = 2038, .mo = 1, .d = 19, .h = 3, .mi = 14, .s = 8, .wd = 2 },
        .{ .t = 2147483649, .y = 2038, .mo = 1, .d = 19, .h = 3, .mi = 14, .s = 9, .wd = 2 },
        .{ .t = 4102444799, .y = 2099, .mo = 12, .d = 31, .h = 23, .mi = 59, .s = 59, .wd = 4 },
        .{ .t = 4102444800, .y = 2100, .mo = 1, .d = 1, .h = 0, .mi = 0, .s = 0, .wd = 5 },
        .{ .t = 4294967295, .y = 2106, .mo = 2, .d = 7, .h = 6, .mi = 28, .s = 15, .wd = 0 },
        .{ .t = 4294967296, .y = 2106, .mo = 2, .d = 7, .h = 6, .mi = 28, .s = 16, .wd = 0 },
        .{ .t = 5000000000, .y = 2128, .mo = 6, .d = 11, .h = 8, .mi = 53, .s = 20, .wd = 5 },
        .{ .t = 10000000000, .y = 2286, .mo = 11, .d = 20, .h = 17, .mi = 46, .s = 40, .wd = 6 },
        .{ .t = 32503679999, .y = 2999, .mo = 12, .d = 31, .h = 23, .mi = 59, .s = 59, .wd = 2 },
        .{ .t = 32503680000, .y = 3000, .mo = 1, .d = 1, .h = 0, .mi = 0, .s = 0, .wd = 3 },
        .{ .t = 951827696, .y = 2000, .mo = 2, .d = 29, .h = 12, .mi = 34, .s = 56, .wd = 2 },
        .{ .t = 978307199, .y = 2000, .mo = 12, .d = 31, .h = 23, .mi = 59, .s = 59, .wd = 0 },
        .{ .t = 978307200, .y = 2001, .mo = 1, .d = 1, .h = 0, .mi = 0, .s = 0, .wd = 1 },
        .{ .t = 946684799, .y = 1999, .mo = 12, .d = 31, .h = 23, .mi = 59, .s = 59, .wd = 5 },
        .{ .t = 946684800, .y = 2000, .mo = 1, .d = 1, .h = 0, .mi = 0, .s = 0, .wd = 6 },
        .{ .t = 915148799, .y = 1998, .mo = 12, .d = 31, .h = 23, .mi = 59, .s = 59, .wd = 4 },
        .{ .t = 915148800, .y = 1999, .mo = 1, .d = 1, .h = 0, .mi = 0, .s = 0, .wd = 5 },
        .{ .t = 1230768000, .y = 2009, .mo = 1, .d = 1, .h = 0, .mi = 0, .s = 0, .wd = 4 },
        .{ .t = 1262303999, .y = 2009, .mo = 12, .d = 31, .h = 23, .mi = 59, .s = 59, .wd = 4 },
        .{ .t = 1262304000, .y = 2010, .mo = 1, .d = 1, .h = 0, .mi = 0, .s = 0, .wd = 5 },
        .{ .t = 1293839999, .y = 2010, .mo = 12, .d = 31, .h = 23, .mi = 59, .s = 59, .wd = 5 },
        .{ .t = 1293840000, .y = 2011, .mo = 1, .d = 1, .h = 0, .mi = 0, .s = 0, .wd = 6 },
        .{ .t = 1325375999, .y = 2011, .mo = 12, .d = 31, .h = 23, .mi = 59, .s = 59, .wd = 6 },
        .{ .t = 1325376000, .y = 2012, .mo = 1, .d = 1, .h = 0, .mi = 0, .s = 0, .wd = 0 },
        .{ .t = 1356998399, .y = 2012, .mo = 12, .d = 31, .h = 23, .mi = 59, .s = 59, .wd = 1 },
        .{ .t = 1356998400, .y = 2013, .mo = 1, .d = 1, .h = 0, .mi = 0, .s = 0, .wd = 2 },
        .{ .t = 1388534399, .y = 2013, .mo = 12, .d = 31, .h = 23, .mi = 59, .s = 59, .wd = 2 },
        .{ .t = 1388534400, .y = 2014, .mo = 1, .d = 1, .h = 0, .mi = 0, .s = 0, .wd = 3 },
        .{ .t = 1420070399, .y = 2014, .mo = 12, .d = 31, .h = 23, .mi = 59, .s = 59, .wd = 3 },
        .{ .t = 1420070400, .y = 2015, .mo = 1, .d = 1, .h = 0, .mi = 0, .s = 0, .wd = 4 },
        .{ .t = 1451606399, .y = 2015, .mo = 12, .d = 31, .h = 23, .mi = 59, .s = 59, .wd = 4 },
        .{ .t = 1451606400, .y = 2016, .mo = 1, .d = 1, .h = 0, .mi = 0, .s = 0, .wd = 5 },
        .{ .t = 1483228799, .y = 2016, .mo = 12, .d = 31, .h = 23, .mi = 59, .s = 59, .wd = 6 },
        .{ .t = 1483228800, .y = 2017, .mo = 1, .d = 1, .h = 0, .mi = 0, .s = 0, .wd = 0 },
        .{ .t = 1514764799, .y = 2017, .mo = 12, .d = 31, .h = 23, .mi = 59, .s = 59, .wd = 0 },
        .{ .t = 1514764800, .y = 2018, .mo = 1, .d = 1, .h = 0, .mi = 0, .s = 0, .wd = 1 },
        .{ .t = 1546300799, .y = 2018, .mo = 12, .d = 31, .h = 23, .mi = 59, .s = 59, .wd = 1 },
        .{ .t = 1546300800, .y = 2019, .mo = 1, .d = 1, .h = 0, .mi = 0, .s = 0, .wd = 2 },
        .{ .t = 1577836799, .y = 2019, .mo = 12, .d = 31, .h = 23, .mi = 59, .s = 59, .wd = 2 },
        .{ .t = 1577836800, .y = 2020, .mo = 1, .d = 1, .h = 0, .mi = 0, .s = 0, .wd = 3 },
        .{ .t = 1609459199, .y = 2020, .mo = 12, .d = 31, .h = 23, .mi = 59, .s = 59, .wd = 4 },
        .{ .t = 1609459200, .y = 2021, .mo = 1, .d = 1, .h = 0, .mi = 0, .s = 0, .wd = 5 },
        .{ .t = 1640995199, .y = 2021, .mo = 12, .d = 31, .h = 23, .mi = 59, .s = 59, .wd = 5 },
        .{ .t = 1640995200, .y = 2022, .mo = 1, .d = 1, .h = 0, .mi = 0, .s = 0, .wd = 6 },
        .{ .t = 1672531199, .y = 2022, .mo = 12, .d = 31, .h = 23, .mi = 59, .s = 59, .wd = 6 },
        .{ .t = 1672531200, .y = 2023, .mo = 1, .d = 1, .h = 0, .mi = 0, .s = 0, .wd = 0 },
        .{ .t = 1704067199, .y = 2023, .mo = 12, .d = 31, .h = 23, .mi = 59, .s = 59, .wd = 0 },
        .{ .t = 1704067200, .y = 2024, .mo = 1, .d = 1, .h = 0, .mi = 0, .s = 0, .wd = 1 },
        .{ .t = -62167219200, .y = 0, .mo = 1, .d = 1, .h = 0, .mi = 0, .s = 0, .wd = 6 },
        .{ .t = -62135596801, .y = 0, .mo = 12, .d = 31, .h = 23, .mi = 59, .s = 59, .wd = 0 },
        .{ .t = -30610224000, .y = 1000, .mo = 1, .d = 1, .h = 0, .mi = 0, .s = 0, .wd = 3 },
        .{ .t = -12219292800, .y = 1582, .mo = 10, .d = 15, .h = 0, .mi = 0, .s = 0, .wd = 5 },
        .{ .t = -12219292801, .y = 1582, .mo = 10, .d = 14, .h = 23, .mi = 59, .s = 59, .wd = 4 },
    };
    for (v) |x| {
        const c = civil(x.t);
        errdefer std.debug.print("civil({d})\n", .{x.t});
        try std.testing.expectEqual(x.y, c.year);
        try std.testing.expectEqual(x.mo, c.month);
        try std.testing.expectEqual(x.d, c.day);
        try std.testing.expectEqual(x.h, c.hour);
        try std.testing.expectEqual(x.mi, c.min);
        try std.testing.expectEqual(x.s, c.sec);
        try std.testing.expectEqual(x.wd, c.wday);
    }
}

test "modeString: stat -c %f %A" {
    const V = struct { m: u32, s: []const u8 };
    const v = [_]V{
        .{ .m = 0x8000, .s = "----------" },
        .{ .m = 0x4000, .s = "d---------" },
        .{ .m = 0x81ff, .s = "-rwxrwxrwx" },
        .{ .m = 0x41ff, .s = "drwxrwxrwx" },
        .{ .m = 0x81a4, .s = "-rw-r--r--" },
        .{ .m = 0x41a4, .s = "drw-r--r--" },
        .{ .m = 0x81ed, .s = "-rwxr-xr-x" },
        .{ .m = 0x41ed, .s = "drwxr-xr-x" },
        .{ .m = 0x81c0, .s = "-rwx------" },
        .{ .m = 0x41c0, .s = "drwx------" },
        .{ .m = 0x8049, .s = "---x--x--x" },
        .{ .m = 0x4049, .s = "d--x--x--x" },
        .{ .m = 0x8111, .s = "-r---w---x" },
        .{ .m = 0x4111, .s = "dr---w---x" },
        .{ .m = 0x8054, .s = "---x-w-r--" },
        .{ .m = 0x4054, .s = "d--x-w-r--" },
        .{ .m = 0x81a2, .s = "-rw-r---w-" },
        .{ .m = 0x41a2, .s = "drw-r---w-" },
        .{ .m = 0x8004, .s = "-------r--" },
        .{ .m = 0x4004, .s = "d------r--" },
        .{ .m = 0x8020, .s = "----r-----" },
        .{ .m = 0x4020, .s = "d---r-----" },
        .{ .m = 0x8100, .s = "-r--------" },
        .{ .m = 0x4100, .s = "dr--------" },
        .{ .m = 0x8200, .s = "---------T" },
        .{ .m = 0x4200, .s = "d--------T" },
        .{ .m = 0x83ff, .s = "-rwxrwxrwt" },
        .{ .m = 0x43ff, .s = "drwxrwxrwt" },
        .{ .m = 0x83a4, .s = "-rw-r--r-T" },
        .{ .m = 0x43a4, .s = "drw-r--r-T" },
        .{ .m = 0x83ed, .s = "-rwxr-xr-t" },
        .{ .m = 0x43ed, .s = "drwxr-xr-t" },
        .{ .m = 0x83c0, .s = "-rwx-----T" },
        .{ .m = 0x43c0, .s = "drwx-----T" },
        .{ .m = 0x8249, .s = "---x--x--t" },
        .{ .m = 0x4249, .s = "d--x--x--t" },
        .{ .m = 0x8311, .s = "-r---w---t" },
        .{ .m = 0x4311, .s = "dr---w---t" },
        .{ .m = 0x8254, .s = "---x-w-r-T" },
        .{ .m = 0x4254, .s = "d--x-w-r-T" },
        .{ .m = 0x83a2, .s = "-rw-r---wT" },
        .{ .m = 0x43a2, .s = "drw-r---wT" },
        .{ .m = 0x8204, .s = "-------r-T" },
        .{ .m = 0x4204, .s = "d------r-T" },
        .{ .m = 0x8220, .s = "----r----T" },
        .{ .m = 0x4220, .s = "d---r----T" },
        .{ .m = 0x8300, .s = "-r-------T" },
        .{ .m = 0x4300, .s = "dr-------T" },
        .{ .m = 0x8400, .s = "------S---" },
        .{ .m = 0x4400, .s = "d-----S---" },
        .{ .m = 0x85ff, .s = "-rwxrwsrwx" },
        .{ .m = 0x45ff, .s = "drwxrwsrwx" },
        .{ .m = 0x85a4, .s = "-rw-r-Sr--" },
        .{ .m = 0x45a4, .s = "drw-r-Sr--" },
        .{ .m = 0x85ed, .s = "-rwxr-sr-x" },
        .{ .m = 0x45ed, .s = "drwxr-sr-x" },
        .{ .m = 0x85c0, .s = "-rwx--S---" },
        .{ .m = 0x45c0, .s = "drwx--S---" },
        .{ .m = 0x8449, .s = "---x--s--x" },
        .{ .m = 0x4449, .s = "d--x--s--x" },
        .{ .m = 0x8511, .s = "-r---wS--x" },
        .{ .m = 0x4511, .s = "dr---wS--x" },
        .{ .m = 0x8454, .s = "---x-wSr--" },
        .{ .m = 0x4454, .s = "d--x-wSr--" },
        .{ .m = 0x85a2, .s = "-rw-r-S-w-" },
        .{ .m = 0x45a2, .s = "drw-r-S-w-" },
        .{ .m = 0x8404, .s = "------Sr--" },
        .{ .m = 0x4404, .s = "d-----Sr--" },
        .{ .m = 0x8420, .s = "----r-S---" },
        .{ .m = 0x4420, .s = "d---r-S---" },
        .{ .m = 0x8500, .s = "-r----S---" },
        .{ .m = 0x4500, .s = "dr----S---" },
        .{ .m = 0x8600, .s = "------S--T" },
        .{ .m = 0x4600, .s = "d-----S--T" },
        .{ .m = 0x87ff, .s = "-rwxrwsrwt" },
        .{ .m = 0x47ff, .s = "drwxrwsrwt" },
        .{ .m = 0x87a4, .s = "-rw-r-Sr-T" },
        .{ .m = 0x47a4, .s = "drw-r-Sr-T" },
        .{ .m = 0x87ed, .s = "-rwxr-sr-t" },
        .{ .m = 0x47ed, .s = "drwxr-sr-t" },
        .{ .m = 0x87c0, .s = "-rwx--S--T" },
        .{ .m = 0x47c0, .s = "drwx--S--T" },
        .{ .m = 0x8649, .s = "---x--s--t" },
        .{ .m = 0x4649, .s = "d--x--s--t" },
        .{ .m = 0x8711, .s = "-r---wS--t" },
        .{ .m = 0x4711, .s = "dr---wS--t" },
        .{ .m = 0x8654, .s = "---x-wSr-T" },
        .{ .m = 0x4654, .s = "d--x-wSr-T" },
        .{ .m = 0x87a2, .s = "-rw-r-S-wT" },
        .{ .m = 0x47a2, .s = "drw-r-S-wT" },
        .{ .m = 0x8604, .s = "------Sr-T" },
        .{ .m = 0x4604, .s = "d-----Sr-T" },
        .{ .m = 0x8620, .s = "----r-S--T" },
        .{ .m = 0x4620, .s = "d---r-S--T" },
        .{ .m = 0x8700, .s = "-r----S--T" },
        .{ .m = 0x4700, .s = "dr----S--T" },
        .{ .m = 0x8800, .s = "---S------" },
        .{ .m = 0x4800, .s = "d--S------" },
        .{ .m = 0x89ff, .s = "-rwsrwxrwx" },
        .{ .m = 0x49ff, .s = "drwsrwxrwx" },
        .{ .m = 0x89a4, .s = "-rwSr--r--" },
        .{ .m = 0x49a4, .s = "drwSr--r--" },
        .{ .m = 0x89ed, .s = "-rwsr-xr-x" },
        .{ .m = 0x49ed, .s = "drwsr-xr-x" },
        .{ .m = 0x89c0, .s = "-rws------" },
        .{ .m = 0x49c0, .s = "drws------" },
        .{ .m = 0x8849, .s = "---s--x--x" },
        .{ .m = 0x4849, .s = "d--s--x--x" },
        .{ .m = 0x8911, .s = "-r-S-w---x" },
        .{ .m = 0x4911, .s = "dr-S-w---x" },
        .{ .m = 0x8854, .s = "---s-w-r--" },
        .{ .m = 0x4854, .s = "d--s-w-r--" },
        .{ .m = 0x89a2, .s = "-rwSr---w-" },
        .{ .m = 0x49a2, .s = "drwSr---w-" },
        .{ .m = 0x8804, .s = "---S---r--" },
        .{ .m = 0x4804, .s = "d--S---r--" },
        .{ .m = 0x8820, .s = "---Sr-----" },
        .{ .m = 0x4820, .s = "d--Sr-----" },
        .{ .m = 0x8900, .s = "-r-S------" },
        .{ .m = 0x4900, .s = "dr-S------" },
        .{ .m = 0x8a00, .s = "---S-----T" },
        .{ .m = 0x4a00, .s = "d--S-----T" },
        .{ .m = 0x8bff, .s = "-rwsrwxrwt" },
        .{ .m = 0x4bff, .s = "drwsrwxrwt" },
        .{ .m = 0x8ba4, .s = "-rwSr--r-T" },
        .{ .m = 0x4ba4, .s = "drwSr--r-T" },
        .{ .m = 0x8bed, .s = "-rwsr-xr-t" },
        .{ .m = 0x4bed, .s = "drwsr-xr-t" },
        .{ .m = 0x8bc0, .s = "-rws-----T" },
        .{ .m = 0x4bc0, .s = "drws-----T" },
        .{ .m = 0x8a49, .s = "---s--x--t" },
        .{ .m = 0x4a49, .s = "d--s--x--t" },
        .{ .m = 0x8b11, .s = "-r-S-w---t" },
        .{ .m = 0x4b11, .s = "dr-S-w---t" },
        .{ .m = 0x8a54, .s = "---s-w-r-T" },
        .{ .m = 0x4a54, .s = "d--s-w-r-T" },
        .{ .m = 0x8ba2, .s = "-rwSr---wT" },
        .{ .m = 0x4ba2, .s = "drwSr---wT" },
        .{ .m = 0x8a04, .s = "---S---r-T" },
        .{ .m = 0x4a04, .s = "d--S---r-T" },
        .{ .m = 0x8a20, .s = "---Sr----T" },
        .{ .m = 0x4a20, .s = "d--Sr----T" },
        .{ .m = 0x8b00, .s = "-r-S-----T" },
        .{ .m = 0x4b00, .s = "dr-S-----T" },
        .{ .m = 0x8c00, .s = "---S--S---" },
        .{ .m = 0x4c00, .s = "d--S--S---" },
        .{ .m = 0x8dff, .s = "-rwsrwsrwx" },
        .{ .m = 0x4dff, .s = "drwsrwsrwx" },
        .{ .m = 0x8da4, .s = "-rwSr-Sr--" },
        .{ .m = 0x4da4, .s = "drwSr-Sr--" },
        .{ .m = 0x8ded, .s = "-rwsr-sr-x" },
        .{ .m = 0x4ded, .s = "drwsr-sr-x" },
        .{ .m = 0x8dc0, .s = "-rws--S---" },
        .{ .m = 0x4dc0, .s = "drws--S---" },
        .{ .m = 0x8c49, .s = "---s--s--x" },
        .{ .m = 0x4c49, .s = "d--s--s--x" },
        .{ .m = 0x8d11, .s = "-r-S-wS--x" },
        .{ .m = 0x4d11, .s = "dr-S-wS--x" },
        .{ .m = 0x8c54, .s = "---s-wSr--" },
        .{ .m = 0x4c54, .s = "d--s-wSr--" },
        .{ .m = 0x8da2, .s = "-rwSr-S-w-" },
        .{ .m = 0x4da2, .s = "drwSr-S-w-" },
        .{ .m = 0x8c04, .s = "---S--Sr--" },
        .{ .m = 0x4c04, .s = "d--S--Sr--" },
        .{ .m = 0x8c20, .s = "---Sr-S---" },
        .{ .m = 0x4c20, .s = "d--Sr-S---" },
        .{ .m = 0x8d00, .s = "-r-S--S---" },
        .{ .m = 0x4d00, .s = "dr-S--S---" },
        .{ .m = 0x8e00, .s = "---S--S--T" },
        .{ .m = 0x4e00, .s = "d--S--S--T" },
        .{ .m = 0x8fff, .s = "-rwsrwsrwt" },
        .{ .m = 0x4fff, .s = "drwsrwsrwt" },
        .{ .m = 0x8fa4, .s = "-rwSr-Sr-T" },
        .{ .m = 0x4fa4, .s = "drwSr-Sr-T" },
        .{ .m = 0x8fed, .s = "-rwsr-sr-t" },
        .{ .m = 0x4fed, .s = "drwsr-sr-t" },
        .{ .m = 0x8fc0, .s = "-rws--S--T" },
        .{ .m = 0x4fc0, .s = "drws--S--T" },
        .{ .m = 0x8e49, .s = "---s--s--t" },
        .{ .m = 0x4e49, .s = "d--s--s--t" },
        .{ .m = 0x8f11, .s = "-r-S-wS--t" },
        .{ .m = 0x4f11, .s = "dr-S-wS--t" },
        .{ .m = 0x8e54, .s = "---s-wSr-T" },
        .{ .m = 0x4e54, .s = "d--s-wSr-T" },
        .{ .m = 0x8fa2, .s = "-rwSr-S-wT" },
        .{ .m = 0x4fa2, .s = "drwSr-S-wT" },
        .{ .m = 0x8e04, .s = "---S--Sr-T" },
        .{ .m = 0x4e04, .s = "d--S--Sr-T" },
        .{ .m = 0x8e20, .s = "---Sr-S--T" },
        .{ .m = 0x4e20, .s = "d--Sr-S--T" },
        .{ .m = 0x8f00, .s = "-r-S--S--T" },
        .{ .m = 0x4f00, .s = "dr-S--S--T" },
        .{ .m = 0x11b4, .s = "prw-rw-r--" },
        .{ .m = 0xa1ff, .s = "lrwxrwxrwx" },
        .{ .m = 0x21b6, .s = "crw-rw-rw-" },
        .{ .m = 0x61b0, .s = "brw-rw----" },
        .{ .m = 0xc1fd, .s = "srwxrwxr-x" },
    };
    for (v) |x| {
        errdefer std.debug.print("modeString({x})\n", .{x.m});
        try std.testing.expectEqualStrings(x.s, &modeString(x.m));
    }
}

test "human: du -h and du --si of a file of that size" {
    const V = struct { n: u128, h: []const u8, si: []const u8 };
    const v = [_]V{
        .{ .n = 0, .h = "0", .si = "0" },
        .{ .n = 1, .h = "1", .si = "1" },
        .{ .n = 9, .h = "9", .si = "9" },
        .{ .n = 10, .h = "10", .si = "10" },
        .{ .n = 99, .h = "99", .si = "99" },
        .{ .n = 100, .h = "100", .si = "100" },
        .{ .n = 512, .h = "512", .si = "512" },
        .{ .n = 999, .h = "999", .si = "999" },
        .{ .n = 1000, .h = "1000", .si = "1.0k" },
        .{ .n = 1001, .h = "1001", .si = "1.1k" },
        .{ .n = 1023, .h = "1023", .si = "1.1k" },
        .{ .n = 1024, .h = "1.0K", .si = "1.1k" },
        .{ .n = 1025, .h = "1.1K", .si = "1.1k" },
        .{ .n = 1535, .h = "1.5K", .si = "1.6k" },
        .{ .n = 1536, .h = "1.5K", .si = "1.6k" },
        .{ .n = 1999, .h = "2.0K", .si = "2.0k" },
        .{ .n = 2000, .h = "2.0K", .si = "2.0k" },
        .{ .n = 2047, .h = "2.0K", .si = "2.1k" },
        .{ .n = 2048, .h = "2.0K", .si = "2.1k" },
        .{ .n = 4095, .h = "4.0K", .si = "4.1k" },
        .{ .n = 4096, .h = "4.0K", .si = "4.1k" },
        .{ .n = 9999, .h = "9.8K", .si = "10k" },
        .{ .n = 10000, .h = "9.8K", .si = "10k" },
        .{ .n = 10239, .h = "10K", .si = "11k" },
        .{ .n = 10240, .h = "10K", .si = "11k" },
        .{ .n = 10241, .h = "11K", .si = "11k" },
        .{ .n = 10137, .h = "9.9K", .si = "11k" },
        .{ .n = 10138, .h = "10K", .si = "11k" },
        .{ .n = 102399, .h = "100K", .si = "103k" },
        .{ .n = 102400, .h = "100K", .si = "103k" },
        .{ .n = 102401, .h = "101K", .si = "103k" },
        .{ .n = 1000000, .h = "977K", .si = "1.0M" },
        .{ .n = 1023999, .h = "1000K", .si = "1.1M" },
        .{ .n = 1024000, .h = "1000K", .si = "1.1M" },
        // hand: 1048575 rounds up into the next unit (GNU), du of uutils shows 1024K/1.1M
        .{ .n = 1048575, .h = "1.0M", .si = "1.1M" },
        .{ .n = 1048576, .h = "1.0M", .si = "1.1M" },
        .{ .n = 1048577, .h = "1.1M", .si = "1.1M" },
        .{ .n = 1048576000, .h = "1000M", .si = "1.1G" },
        // hand: 1073741823 rounds up into the next unit (GNU), du of uutils shows 1024M/1.1G
        .{ .n = 1073741823, .h = "1.0G", .si = "1.1G" },
        .{ .n = 1073741824, .h = "1.0G", .si = "1.1G" },
        .{ .n = 1073741825, .h = "1.1G", .si = "1.1G" },
        .{ .n = 2147483647, .h = "2.0G", .si = "2.2G" },
        .{ .n = 2502656, .h = "2.4M", .si = "2.6M" },
        .{ .n = 9999999, .h = "9.6M", .si = "10M" },
        .{ .n = 10485760, .h = "10M", .si = "11M" },
        .{ .n = 10485761, .h = "11M", .si = "11M" },
        .{ .n = 99999999, .h = "96M", .si = "100M" },
        .{ .n = 100000000, .h = "96M", .si = "100M" },
        // hand: 999999999 rounds up into the next unit (GNU), du of uutils shows 954M/1000M
        .{ .n = 999999999, .h = "954M", .si = "1.0G" },
        .{ .n = 1000000000, .h = "954M", .si = "1.0G" },
        // hand: 1099511627775 rounds up into the next unit (GNU), du of uutils shows 1024G/1.1T
        .{ .n = 1099511627775, .h = "1.0T", .si = "1.1T" },
        .{ .n = 1099511627776, .h = "1.0T", .si = "1.1T" },
        .{ .n = 1099511627777, .h = "1.1T", .si = "1.1T" },
        .{ .n = 1000000000000, .h = "932G", .si = "1.0T" },
        .{ .n = 5000000000000, .h = "4.6T", .si = "5.0T" },
        // hand: 999999999999999 rounds up into the next unit (GNU), du of uutils shows 910T/1000T
        .{ .n = 999999999999999, .h = "910T", .si = "1.0P" },
        // hand: 1125899906842623 rounds up into the next unit (GNU), du of uutils shows 1024T/1.2P
        .{ .n = 1125899906842623, .h = "1.0P", .si = "1.2P" },
        .{ .n = 1125899906842624, .h = "1.0P", .si = "1.2P" },
        .{ .n = 1125899906842625, .h = "1.1P", .si = "1.2P" },
        .{ .n = 1000000000000000, .h = "910T", .si = "1.0P" },
        // hand: 9007199254740993 rounds up into the next unit (GNU), du of uutils shows 8.0P/9.1P
        .{ .n = 9007199254740993, .h = "8.1P", .si = "9.1P" },
        .{ .n = 1152921504606846976, .h = "1.0E", .si = "1.2E" },
        .{ .n = 7000000000000000000, .h = "6.1E", .si = "7.0E" },
    };
    var buf: [40]u8 = undefined;
    var bad: usize = 0;
    for (v) |x| {
        const h = human(&buf, x.n, 1024);
        if (!std.mem.eql(u8, h, x.h)) {
            std.debug.print("human({d}, 1024) = {s}, du -h says {s}\n", .{ x.n, h, x.h });
            bad += 1;
        }
        const si = human(&buf, x.n, 1000);
        if (!std.mem.eql(u8, si, x.si)) {
            std.debug.print("human({d}, 1000) = {s}, du --si says {s}\n", .{ x.n, si, x.si });
            bad += 1;
        }
    }
    try std.testing.expectEqual(@as(usize, 0), bad);
}

test "devMajor, devMinor: python os.major, os.minor" {
    if (builtin.os.tag != .linux) return;
    const v = [_][3]u64{
        .{ 0, 0, 0 },
        .{ 1, 0, 1 },
        .{ 256, 1, 0 },
        .{ 2049, 8, 1 },
        .{ 64768, 253, 0 },
        .{ 4660, 18, 52 },
        .{ 2049, 8, 1 },
        .{ 66309, 259, 5 },
        .{ 1354598325666072, 316353, 24 },
        .{ 738964244, 2995, 180244 },
        .{ 876846, 3425, 46 },
        .{ 259787, 1014, 203 },
        .{ 1196268651214806, 279287, 214 },
        .{ 647008, 2527, 96 },
        .{ 3672244950, 514, 896726 },
        .{ 4081387162336409, 950396, 153 },
        .{ 721282578419392, 171662, 720320 },
        .{ 1417229918, 2358, 345950 },
        .{ 4398047177315805, 1025429, 162781 },
        .{ 3149001302256105, 734377, 233 },
        .{ 2659754829, 2211, 649293 },
        .{ 3465664617015093, 809063, 968245 },
        .{ 1037940851425166, 245567, 457614 },
        .{ 2216615442413000, 519285, 200 },
        .{ 4028611780656818, 942014, 287154 },
        .{ 3729543442078658, 870939, 194 },
        .{ 173942, 679, 118 },
        .{ 1636073302507664, 382400, 144 },
        .{ 3324923625925711, 774380, 113231 },
        .{ 3571214657059885, 834812, 217133 },
        .{ 1793904688, 3280, 437808 },
        .{ 985162418784282, 230536, 26 },
        .{ 897201489261069, 212786, 13 },
        .{ 1337009267338298, 311532, 763706 },
        .{ 1037943102830949, 241913, 1007461 },
        .{ 2942958303, 2554, 718559 },
        .{ 1003625, 3920, 105 },
        .{ 56709, 221, 133 },
        .{ 2005509209136754, 467230, 114 },
        .{ 840444, 3282, 252 },
        .{ 2515684267458390, 585983, 406102 },
        .{ 3131409116906281, 732995, 41 },
        .{ 1755791930, 1858, 428602 },
        .{ 4310086611097664, 1005528, 251456 },
        .{ 418014, 1632, 222 },
        .{ 4169348092671531, 971318, 43 },
        .{ 1255411829, 1040, 306549 },
        .{ 734730, 2870, 10 },
        .{ 240415827, 1140, 58707 },
        .{ 2227621815, 1743, 543927 },
        .{ 545357767569130, 127726, 234 },
        .{ 158329675004509, 39226, 93 },
        .{ 1266637925230310, 296870, 129510 },
        .{ 1644130350, 3952, 401198 },
        .{ 879609846479390, 204986, 132894 },
        .{ 1794402976629479, 418178, 231 },
        .{ 1811995163335238, 424858, 70 },
        .{ 3975836113163344, 927188, 504656 },
        .{ 1899957420186170, 446042, 323898 },
        .{ 300015, 1171, 239 },
        .{ 1387052730, 3262, 338618 },
        .{ 3043451249232483, 711178, 747875 },
        .{ 3939693422, 755, 961902 },
        .{ 3448068465527959, 806028, 151 },
        .{ 479367, 1872, 135 },
        .{ 2221264774, 1487, 542342 },
        .{ 4450823069490221, 1037276, 45 },
        .{ 384393, 1501, 137 },
        .{ 546338, 2134, 34 },
        .{ 87960931178197, 24214, 213 },
        .{ 90450, 353, 82 },
        .{ 1811996930794111, 423138, 431743 },
        .{ 1600889085320138, 373083, 38090 },
        .{ 77409, 302, 97 },
        .{ 949981423249449, 222888, 824361 },
        .{ 2058286967331731, 481435, 293011 },
        .{ 607854428, 2847, 148316 },
        .{ 3272460334, 3528, 798766 },
        .{ 508139, 1984, 235 },
        .{ 3128466187, 2203, 763659 },
        .{ 1871338177, 2650, 456897 },
        .{ 720945467, 2241, 175931 },
        .{ 780725313, 2284, 190529 },
        .{ 1284229581933333, 301707, 21 },
        .{ 1333368531, 2454, 325587 },
        .{ 683921, 2671, 145 },
        .{ 900213, 3516, 117 },
        .{ 1196271886027841, 279116, 789825 },
        .{ 106490, 415, 250 },
        .{ 4070481881, 3743, 993753 },
        .{ 1981964592, 609, 483888 },
        .{ 1036021, 4046, 245 },
        .{ 2181453895, 1624, 532551 },
        .{ 105557288953256, 26149, 1018792 },
        .{ 1952735104030764, 456536, 598828 },
        .{ 976998, 3816, 102 },
    };
    for (v) |x| {
        try std.testing.expectEqual(x[1], devMajor(x[0]));
        try std.testing.expectEqual(x[2], devMinor(x[0]));
    }
}

test "names lookup: awk -F: on the same text" {
    const text =
        "root:x:0:0:root:/root:/bin/sh\n" ++
        "# comment:x:5:5\n" ++
        "daemon:x:1:1:daemon:/usr/sbin:/bin/sh\n" ++
        "bin:x:2:2::/bin:/bin/sh\n" ++
        ":x:3:3:noname::\n" ++
        "bad\n" ++
        "onlyname:x\n" ++
        "two:x:7\n" ++
        "dup1:x:1000:1000::/h:/bin/sh\n" ++
        "dup2:x:1000:1000::/h2:/bin/sh\n" ++
        "big:x:4294967294:1::\n" ++
        "neg:x:-5:1::\n" ++
        "sp ace:x:42:1::\n" ++
        "tab\tx:x:43:1::\n" ++
        "padded:x: 44:1::\n" ++
        "zeros:x:0046:1::\n" ++
        "hex:x:0x2f:1::\n" ++
        "empty::48:1::\n" ++
        "nofield:x::1::\n" ++
        "nl:x:49:1\n" ++
        "last:x:50:50:no newline at end\n" ++
        "trail:x:51:1::";
    const V = struct { id: u32, name: ?[]const u8 };
    const v = [_]V{
        .{ .id = 0, .name = "root" },
        .{ .id = 1, .name = "daemon" },
        .{ .id = 2, .name = "bin" },
        .{ .id = 3, .name = null },
        .{ .id = 4, .name = null },
        .{ .id = 5, .name = null },
        .{ .id = 6, .name = null },
        .{ .id = 7, .name = "two" },
        .{ .id = 8, .name = null },
        .{ .id = 9, .name = null },
        .{ .id = 42, .name = "sp ace" },
        .{ .id = 43, .name = "tab\tx" },
        .{ .id = 44, .name = null },
        .{ .id = 45, .name = null },
        .{ .id = 46, .name = "zeros" },
        .{ .id = 47, .name = null },
        .{ .id = 48, .name = "empty" },
        .{ .id = 49, .name = "nl" },
        .{ .id = 50, .name = "last" },
        .{ .id = 51, .name = "trail" },
        .{ .id = 52, .name = null },
        .{ .id = 100, .name = null },
        .{ .id = 999, .name = null },
        .{ .id = 1000, .name = "dup1" },
        .{ .id = 1001, .name = null },
        .{ .id = 4294967294, .name = "big" },
        .{ .id = 4294967295, .name = null },
        .{ .id = 65534, .name = null },
    };
    for (v) |x| {
        errdefer std.debug.print("lookup({d})\n", .{x.id});
        const got = Names.lookup(text, x.id);
        if (x.name) |n| try std.testing.expectEqualStrings(n, got.?) else try std.testing.expect(got == null);
    }
}
