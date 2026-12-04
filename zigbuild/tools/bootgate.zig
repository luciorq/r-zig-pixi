//! bootgate: lets `zig build` skip R's bootstrap when nothing it reads has
//! changed since the last one finished (build.zig's bootstrap(); backlog
//! M-19, .github/devdocs/wave2-build/PLAN.md).
//!
//!   bootgate check <stamp> <decision-out> <key>... -- <path>... -- <dir>...
//!   bootgate run <decision> -- <command>...
//!   bootgate stamp <stamp> <decision> <key>... -- <path>... -- <dir>...
//!   bootgate op <op> <arg>...
//!
//! The state is one digest of the keys, the paths and the dirs:
//! - a key is text, taken as it is: build.zig's digest of every bootstrap
//!   step's command, stdin, environment and working directory;
//! - a path (the staged library payload, bootgate itself) counts by its
//!   contents, not its name, as zig's cache can put the same bytes in
//!   another o/<hash>: an op that changes runs the bootstrap again;
//! - a dir (R_HOME, the launchers, R's sources) by its name and every
//!   entry under it: path, kind, size and the SHA-256 of a file's bytes
//!   (a symbolic link's target). Not the mode: the install step resets
//!   the launchers' mode on every build, and the bootstrap's chmod, which
//!   always runs, sets it again. A directory by its path only, as the
//!   install step's atomic copies change its mtime.
//! Bytes, not mtimes: zig 0.17's cache runs a step again when an input's
//! mtime changed, even with the same bytes, and stores an input written in
//! the clock tick of the step's cache check as changed, so a later build
//! can copy the same files into the tree again, or relink into another
//! o/<hash>, at random (b15-release F69, N15-24).
//!
//! Each file's SHA-256 is kept by its path, size and mtime in a cache
//! beside the stamp (<stamp>.digests), so a build hashes only the files
//! whose size or mtime changed: none in a build that changed nothing. A
//! cached digest counts only for a file whose mtime is older than the
//! cache's time less 2 s, the cache's time being the file system's clock
//! when the run that wrote it began: a file written in the clock tick it
//! was hashed in can change again with the same mtime, so such a racy file
//! is hashed on every run until it is older (as git treats the racy
//! entries of its index). A file whose bytes change while its size and
//! mtime are set back as they were (touch -r, a copy that keeps them)
//! keeps its cached digest until its size or mtime changes, as zig's
//! install step (updateFile) does not copy such a file either.
//!
//! check, after the install step, decides for the whole bootstrap: "skip"
//! when the stamp holds this digest, else "run". The decision's second
//! line is the bootstrap's time, which it writes as each package's
//! `Built:` time: the stamp's on a skip; on a run SOURCE_DATE_EPOCH when
//! set, else now. A run removes the stamp first, so a bootstrap that
//! fails or is interrupted runs again next time.
//!
//! run wraps every bootstrap step: on "run" it runs the command (exec on
//! unix; on Windows a child whose exit code it passes on), on "skip" it
//! reads its stdin to the end (the R steps' code) and exits 0. A command
//! whose first word is an op (`@fresh-tree`, `@gzip`, ...: fsops.zig) is
//! that op, run in process: R's bootstrap starts no rm, cp, chmod,
//! mkdir, unzip or gzip (b15-rzig RV6).
//!
//! op runs one op on every build, for the steps no gate decides (the
//! launchers' +x, `zig build check`'s trees).
//!
//! stamp, after the last step, writes the digest of the tree as the
//! bootstrap left it, with its time.
//!
//! R_ZIG_BOOTGATE_LIST on (1, true or yes; rzig/onoff.zig): what the
//! digest covers goes beside the stamp, as <stamp>.check.list and
//! <stamp>.stamp.list, to see why it ran, and what each run hashed and
//! why, as <stamp>.check.hashed.list and <stamp>.stamp.hashed.list.
const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;
const Sha256 = std.crypto.hash.sha2.Sha256;
const onoff = @import("rzig/onoff.zig");
const fsops = @import("fsops.zig");

const usage =
    \\usage: bootgate check <stamp> <decision-out> <key>... -- <path>... -- <dir>...
    \\       bootgate run <decision> -- <command>...
    \\       bootgate stamp <stamp> <decision> <key>... -- <path>... -- <dir>...
    \\       bootgate op <op> <arg>...
    \\
++ fsops.usage;

/// A SHA-256, in hex.
const Hex = [Sha256.digest_length * 2]u8;

/// What the digest covers: `<key>... -- <path>... -- <dir>...` (the top
/// of this file).
const Inputs = struct {
    keys: []const []const u8,
    paths: []const []const u8,
    dirs: []const []const u8,

    /// null without both `--`
    fn parse(args: []const []const u8) ?Inputs {
        const a = indexOfSep(args) orelse return null;
        const rest = args[a + 1 ..];
        const b = indexOfSep(rest) orelse return null;
        return .{ .keys = args[0..a], .paths = rest[0..b], .dirs = rest[b + 1 ..] };
    }

    fn indexOfSep(args: []const []const u8) ?usize {
        for (args, 0..) |a, i| if (std.mem.eql(u8, a, "--")) return i;
        return null;
    }
};

pub fn main(init: std.process.Init) !u8 {
    const arena = init.arena.allocator();
    const io = init.io;
    const args = try init.minimal.args.toSlice(arena);
    const cwd = Io.Dir.cwd();
    if (args.len >= 5 and std.mem.eql(u8, args[1], "run") and std.mem.eql(u8, args[3], "--")) {
        return runStep(arena, io, args[2], args[4..]);
    }
    if (args.len >= 3 and std.mem.eql(u8, args[1], "op")) return fsops.run(arena, io, args[2..]);
    const in = (if (args.len >= 4) Inputs.parse(args[4..]) else null) orelse {
        std.debug.print("{s}", .{usage});
        return 2;
    };
    const mode = args[1];
    if (!std.mem.eql(u8, mode, "check") and !std.mem.eql(u8, mode, "stamp")) {
        std.debug.print("{s}", .{usage});
        return 2;
    }
    const stamp = args[2];
    const decision_path = args[3];
    var list: std.ArrayList(u8) = .empty;
    const list_var = init.environ_map.get("R_ZIG_BOOTGATE_LIST");
    const want_list = switch (onoff.parse(list_var)) {
        .on => true,
        .off => false,
        .other => blk: {
            std.debug.print("bootgate: " ++ onoff.message ++ "\n", .{ "R_ZIG_BOOTGATE_LIST", list_var.? });
            break :blk false;
        },
    };
    if (std.fs.path.dirname(stamp)) |d| try cwd.createDirPath(io, d);
    var digests = try Digests.open(arena, io, stamp, mode);
    const digest = try treeDigest(arena, &digests, in, if (want_list) &list else null);
    try digests.save();
    if (want_list) {
        try cwd.writeFile(io, .{ .sub_path = try std.fmt.allocPrint(arena, "{s}.{s}.list", .{ stamp, mode }), .data = list.items });
        try cwd.writeFile(io, .{ .sub_path = try std.fmt.allocPrint(arena, "{s}.{s}.hashed.list", .{ stamp, mode }), .data = try digests.report() });
    }

    if (std.mem.eql(u8, mode, "check")) {
        const old = cwd.readFileAlloc(io, stamp, arena, .limited(4096)) catch null;
        if (old) |o| if (std.mem.startsWith(u8, o, &digest) and o.len > digest.len and o[digest.len] == '\n') {
            const built = std.mem.trimEnd(u8, o[digest.len + 1 ..], "\n");
            try cwd.writeFile(io, .{ .sub_path = decision_path, .data = try std.fmt.allocPrint(arena, "skip\n{s}\n", .{built}) });
            std.debug.print("r-zig: bootstrap inputs unchanged since {s}: not running it again\n", .{built});
            return 0;
        };
        cwd.deleteFile(io, stamp) catch |err| switch (err) {
            error.FileNotFound => {},
            else => |e| return e,
        };
        const built = try builtTime(arena, io, init.environ_map);
        try cwd.writeFile(io, .{ .sub_path = decision_path, .data = try std.fmt.allocPrint(arena, "run\n{s}\n", .{built}) });
        return 0;
    }
    const dec = try cwd.readFileAlloc(io, decision_path, arena, .limited(4096));
    const nl = std.mem.indexOfScalar(u8, dec, '\n') orelse return error.BadDecision;
    const tmp = try std.fmt.allocPrint(arena, "{s}.tmp", .{stamp});
    try cwd.writeFile(io, .{ .sub_path = tmp, .data = try std.fmt.allocPrint(arena, "{s}\n{s}", .{ &digest, dec[nl + 1 ..] }) });
    try cwd.rename(tmp, cwd, stamp, io);
    return 0;
}

fn runStep(arena: std.mem.Allocator, io: Io, decision_path: []const u8, argv: []const []const u8) !u8 {
    const d = try Io.Dir.cwd().readFileAlloc(io, decision_path, arena, .limited(4096));
    if (std.mem.startsWith(u8, d, "skip\n")) {
        // the Run step writes the R code to stdin: take all of it, so
        // that it never writes to a closed pipe
        var buf: [4096]u8 = undefined;
        var r = Io.File.stdin().readerStreaming(io, &buf);
        _ = r.interface.discardRemaining() catch {};
        return 0;
    }
    if (!std.mem.startsWith(u8, d, "run\n")) return error.BadDecision;
    if (fsops.isOp(argv[0])) return fsops.run(arena, io, argv);
    if (builtin.os.tag == .windows) {
        var child = try std.process.spawn(io, .{ .argv = argv });
        return switch (try child.wait(io)) {
            .exited => |code| code,
            else => 1,
        };
    }
    const err = std.process.replace(io, .{ .argv = argv });
    std.debug.print("error: cannot run {s}: {t}\n", .{ argv[0], err });
    return 127;
}

/// The digests cache, <stamp>.digests: each file's SHA-256 by its path,
/// size and mtime (the top of this file). Its bytes: "bootgate digests 1",
/// the cache's time, then each file's path, size, mtime and digest, every
/// field ended by a NUL, which no path holds.
const Digests = struct {
    arena: std.mem.Allocator,
    io: Io,
    path: []const u8,
    tmp: []const u8,
    /// the cache as the last run left it, and its time
    old: std.StringHashMapUnmanaged(Cached) = .empty,
    old_time: i96 = 0,
    /// this run's cache, the records after the header, and its time (ns)
    out: std.ArrayList(u8) = .empty,
    time: i96,
    /// for the hashed list: the files this run saw, those it hashed, their
    /// bytes, and each one's path with why
    files: usize = 0,
    hashed: usize = 0,
    hashed_bytes: u64 = 0,
    why: std.ArrayList(u8) = .empty,

    const Cached = struct { size: u64, mtime: i96, digest: Hex };
    const magic = "bootgate digests 1";
    /// how much older than the cache's time a file's mtime must be for its
    /// cached digest to count: 2 s, FAT's mtime tick, coarser than any
    /// other file system's (HFS+ 1 s, NTFS 100 ns; ext4, btrfs, APFS 1 ns)
    const racy_ns: i96 = 2 * std.time.ns_per_s;

    /// The cache at <stamp>.digests (none, or one bootgate cannot read,
    /// counts as empty), and this run's time: the mtime of the new cache's
    /// temporary file, made before any file is hashed, from the file
    /// system's clock as the files' mtimes are.
    fn open(arena: std.mem.Allocator, io: Io, stamp: []const u8, mode: []const u8) !Digests {
        const cwd = Io.Dir.cwd();
        const tmp = try std.fmt.allocPrint(arena, "{s}.digests.{s}.tmp", .{ stamp, mode });
        cwd.deleteFile(io, tmp) catch |err| switch (err) {
            error.FileNotFound => {},
            else => |e| return e,
        };
        const time = blk: {
            // .read: on Windows, stat needs a handle that may read the
            // file's attributes (FileAllInformation)
            var f = try cwd.createFile(io, tmp, .{ .read = true, .exclusive = true });
            defer f.close(io);
            break :blk (try f.stat(io)).mtime.nanoseconds;
        };
        var d: Digests = .{
            .arena = arena,
            .io = io,
            .path = try std.fmt.allocPrint(arena, "{s}.digests", .{stamp}),
            .tmp = tmp,
            .time = time,
        };
        try d.out.print(arena, magic ++ "\x00{d}\x00", .{time});
        if (cwd.readFileAlloc(io, d.path, arena, .unlimited)) |data| d.load(data) else |_| {}
        return d;
    }

    /// Takes the records of `data`, all or none.
    fn load(d: *Digests, data: []const u8) void {
        var rest = data;
        if (!std.mem.eql(u8, field(&rest) orelse return, magic)) return;
        const time = std.fmt.parseInt(i96, field(&rest) orelse return, 10) catch return;
        var old: std.StringHashMapUnmanaged(Cached) = .empty;
        while (rest.len > 0) {
            const p = field(&rest) orelse return;
            const size = std.fmt.parseInt(u64, field(&rest) orelse return, 10) catch return;
            const mtime = std.fmt.parseInt(i96, field(&rest) orelse return, 10) catch return;
            const h = field(&rest) orelse return;
            if (h.len != @sizeOf(Hex)) return;
            old.put(d.arena, p, .{ .size = size, .mtime = mtime, .digest = h[0..@sizeOf(Hex)].* }) catch return;
        }
        d.old = old;
        d.old_time = time;
    }

    fn field(rest: *[]const u8) ?[]const u8 {
        const i = std.mem.indexOfScalar(u8, rest.*, 0) orelse return null;
        defer rest.* = rest.*[i + 1 ..];
        return rest.*[0..i];
    }

    /// The SHA-256 of `name` in `dir`, whose stat, taken before it is read,
    /// is `st`: the cached one when `key` (its path) is there with this
    /// size and mtime and that mtime is older than the cache's time less
    /// racy_ns, else hashed now.
    fn digest(d: *Digests, dir: Io.Dir, name: []const u8, key: []const u8, st: Io.File.Stat) !Hex {
        d.files += 1;
        const mtime = st.mtime.nanoseconds;
        const why: []const u8 = if (d.old.get(key)) |c| blk: {
            if (c.size != st.size or c.mtime != mtime) break :blk "stat";
            if (mtime >= d.old_time - racy_ns) break :blk "racy";
            try d.record(key, st.size, mtime, c.digest);
            return c.digest;
        } else "new";
        const h = try fileDigest(d.io, dir, name);
        d.hashed += 1;
        d.hashed_bytes += st.size;
        try d.why.print(d.arena, "{s} {s}\n", .{ why, key });
        try d.record(key, st.size, mtime, h);
        return h;
    }

    fn record(d: *Digests, key: []const u8, size: u64, mtime: i96, h: Hex) !void {
        try d.out.print(d.arena, "{s}\x00{d}\x00{d}\x00{s}\x00", .{ key, size, mtime, &h });
    }

    /// This run's records, as the cache: its temporary file, renamed over
    /// the old one.
    fn save(d: *Digests) !void {
        const cwd = Io.Dir.cwd();
        try cwd.writeFile(d.io, .{ .sub_path = d.tmp, .data = d.out.items });
        try cwd.rename(d.tmp, cwd, d.path, d.io);
    }

    /// The hashed list: how many files this run saw and hashed, then each
    /// file it hashed, after why: new (not in the cache), stat (another
    /// size or mtime), racy (an mtime too close to the cache's time).
    fn report(d: *const Digests) ![]const u8 {
        return std.fmt.allocPrint(d.arena, "files {d} hashed {d} bytes {d} cached {d} cache-time {d} time {d}\n{s}", .{
            d.files, d.hashed, d.hashed_bytes, d.old.count(), d.old_time, d.time, d.why.items,
        });
    }
};

const Entry = struct { path: []const u8, line: []const u8 };

fn lessThan(_: void, a: Entry, b: Entry) bool {
    return std.mem.lessThan(u8, a.path, b.path);
}

fn treeDigest(arena: std.mem.Allocator, digests: *Digests, in: Inputs, list: ?*std.ArrayList(u8)) !Hex {
    var h = Sha256.init(.{});
    h.update("bootgate 2\x00");
    for (in.keys) |k| {
        h.update(k);
        h.update("\x00");
        if (list) |l| try l.print(arena, "key {s}\n", .{k});
    }
    for (in.paths) |p| {
        const c = try contents(arena, digests, p);
        h.update("path\x00");
        h.update(c);
        h.update("\x00");
        if (list) |l| try l.print(arena, "path {s} {s}\n", .{ p, c });
    }
    for (in.dirs) |d| {
        h.update("dir\x00");
        h.update(d);
        h.update("\x00");
        const entries = try walkTree(arena, digests, d) orelse {
            h.update("missing\x00");
            continue;
        };
        for (entries) |e| {
            h.update(e.line);
            if (list) |l| try l.print(arena, "{s}/{s}", .{ d, e.line });
        }
    }
    var out: [Sha256.digest_length]u8 = undefined;
    h.final(&out);
    return std.fmt.bytesToHex(out, .lower);
}

/// A path by its contents, not its name: "file <its SHA-256>", "directory
/// <the SHA-256 of walkTree's lines>", or "missing" (also a directory that
/// is gone before it is read).
fn contents(arena: std.mem.Allocator, digests: *Digests, p: []const u8) ![]const u8 {
    const cwd = Io.Dir.cwd();
    const st = cwd.statFile(digests.io, p, .{}) catch |err| switch (err) {
        error.FileNotFound => return "missing",
        else => |e| return e,
    };
    switch (st.kind) {
        .directory => {
            const entries = try walkTree(arena, digests, p) orelse return "missing";
            var h = Sha256.init(.{});
            for (entries) |e| h.update(e.line);
            var out: [Sha256.digest_length]u8 = undefined;
            h.final(&out);
            return std.fmt.allocPrint(arena, "directory {s}", .{&std.fmt.bytesToHex(out, .lower)});
        },
        .file => return std.fmt.allocPrint(arena, "file {s}", .{&(try digests.digest(cwd, p, p, st))}),
        else => return std.fmt.allocPrint(arena, "{t}", .{st.kind}),
    }
}

/// Every entry under `root`, sorted by path: path, kind, size and the
/// SHA-256 of a file's bytes (by `digests`), a symbolic link's target; a
/// directory by its path only. null when `root` does not exist.
fn walkTree(arena: std.mem.Allocator, digests: *Digests, root: []const u8) !?[]Entry {
    const io = digests.io;
    var dir = Io.Dir.cwd().openDir(io, root, .{ .iterate = true }) catch |err| switch (err) {
        error.FileNotFound => return null,
        else => |e| return e,
    };
    defer dir.close(io);
    var entries: std.ArrayList(Entry) = .empty;
    var walker = try dir.walk(arena);
    defer walker.deinit();
    while (try walker.next(io)) |e| {
        const st = try e.dir.statFile(io, e.basename, .{ .follow_symlinks = false });
        const path = try arena.dupe(u8, e.path);
        std.mem.replaceScalar(u8, path, '\\', '/');
        const line = switch (st.kind) {
            .directory => try std.fmt.allocPrint(arena, "{s}\x00directory\n", .{path}),
            .file => blk: {
                const key = try std.fmt.allocPrint(arena, "{s}/{s}", .{ root, path });
                const h = try digests.digest(e.dir, e.basename, key, st);
                break :blk try std.fmt.allocPrint(arena, "{s}\x00file\x00{d}\x00{s}\n", .{ path, st.size, &h });
            },
            .sym_link => blk: {
                var buf: [Io.Dir.max_path_bytes]u8 = undefined;
                const n = try e.dir.readLink(io, e.basename, &buf);
                break :blk try std.fmt.allocPrint(arena, "{s}\x00sym_link\x00{s}\n", .{ path, buf[0..n] });
            },
            else => try std.fmt.allocPrint(arena, "{s}\x00{t}\n", .{ path, st.kind }),
        };
        try entries.append(arena, .{ .path = path, .line = line });
    }
    std.mem.sort(Entry, entries.items, {}, lessThan);
    return entries.items;
}

/// The SHA-256 of a file's bytes, in hex.
fn fileDigest(io: Io, dir: Io.Dir, name: []const u8) !Hex {
    var file = try dir.openFile(io, name, .{});
    defer file.close(io);
    var rbuf: [64 * 1024]u8 = undefined;
    var r = file.readerStreaming(io, &rbuf);
    var hbuf: [64]u8 = undefined;
    var h: Io.Writer.Hashing(Sha256) = .init(&hbuf);
    _ = try r.interface.streamRemaining(&h.writer);
    try h.writer.flush();
    return std.fmt.bytesToHex(h.hasher.finalResult(), .lower);
}

/// `YYYY-MM-DD HH:MM:SS UTC`, as R writes a `Built:` time: SOURCE_DATE_EPOCH
/// (https://reproducible-builds.org/specs/source-date-epoch/) when set,
/// else now.
fn builtTime(arena: std.mem.Allocator, io: Io, env: *const std.process.Environ.Map) ![]const u8 {
    const secs: u64 = if (env.get("SOURCE_DATE_EPOCH")) |sde|
        std.fmt.parseInt(u64, std.mem.trim(u8, sde, " \n\r\t"), 10) catch {
            std.debug.print("error: SOURCE_DATE_EPOCH must be an integer unix time, not '{s}'\n", .{sde});
            return error.SourceDateEpoch;
        }
    else blk: {
        const ts = Io.Clock.real.now(io);
        break :blk @intCast(@divTrunc(ts.nanoseconds, std.time.ns_per_s));
    };
    const es = std.time.epoch.EpochSeconds{ .secs = secs };
    const yd = es.getEpochDay().calculateYearDay();
    const md = yd.calculateMonthDay();
    const ds = es.getDaySeconds();
    return std.fmt.allocPrint(arena, "{d:0>4}-{d:0>2}-{d:0>2} {d:0>2}:{d:0>2}:{d:0>2} UTC", .{
        yd.year,              md.month.numeric(),      md.day_index + 1,
        ds.getHoursIntoDay(), ds.getMinutesIntoHour(), ds.getSecondsIntoMinute(),
    });
}

test {
    _ = fsops;
}

// ---------------------------------------------------------------------------
// `zig test zigbuild/tools/bootgate.zig` (rzig's test.sh runs it)

const testing = std.testing;

/// Sets a file's mtime through a handle (zig 0.17's Dir.setTimestamps has
/// no Windows implementation).
fn setMtime(dir: Io.Dir, name: []const u8, t: Io.Timestamp) !void {
    var f = try dir.openFile(testing.io, name, .{ .mode = .write_only });
    defer f.close(testing.io);
    try f.setTimestamps(testing.io, .{ .modify_timestamp = .{ .new = t } });
}

fn testDigest(ar: std.mem.Allocator, stamp: []const u8, mode: []const u8, in: Inputs) !struct { Hex, Digests } {
    var d = try Digests.open(ar, testing.io, stamp, mode);
    const h = try treeDigest(ar, &d, in, null);
    try d.save();
    return .{ h, d };
}

test "the digests cache: a file is hashed again only when its size or mtime changed, or while it is racy" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const ar = arena.allocator();
    const io = testing.io;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(io, ".", ar);
    const stamp = try std.fmt.allocPrint(ar, "{s}/s/x.stamp", .{root});
    try tmp.dir.createDirPath(io, "s");
    try tmp.dir.createDirPath(io, "tree/sub");
    try tmp.dir.writeFile(io, .{ .sub_path = "tree/old", .data = "old bytes" });
    try tmp.dir.writeFile(io, .{ .sub_path = "tree/sub/new", .data = "new" });
    const hour_ago: Io.Timestamp = .{ .nanoseconds = Io.Clock.real.now(io).nanoseconds - std.time.ns_per_hour };
    try setMtime(tmp.dir, "tree/old", hour_ago);
    const in: Inputs = .{ .keys = &.{"k"}, .paths = &.{}, .dirs = &.{try std.fmt.allocPrint(ar, "{s}/tree", .{root})} };

    // no cache: both hashed
    const h1, const d1 = try testDigest(ar, stamp, "check", in);
    try testing.expectEqual(@as(usize, 2), d1.files);
    try testing.expectEqual(@as(usize, 2), d1.hashed);
    // old from the cache; new, written within 2 s of the cache's time,
    // hashed again (racy)
    const h2, const d2 = try testDigest(ar, stamp, "stamp", in);
    try testing.expectEqualStrings(&h1, &h2);
    try testing.expectEqual(@as(usize, 1), d2.hashed);
    try testing.expect(std.mem.startsWith(u8, d2.why.items, "racy "));
    try testing.expect(std.mem.endsWith(u8, d2.why.items, "/tree/sub/new\n"));
    // old's bytes changed at the same size and its mtime set back: the
    // cached digest stays (what the cache cannot see)
    try tmp.dir.writeFile(io, .{ .sub_path = "tree/old", .data = "OLD BYTES" });
    try setMtime(tmp.dir, "tree/old", hour_ago);
    const h3, _ = try testDigest(ar, stamp, "check", in);
    try testing.expectEqualStrings(&h1, &h3);
    // another mtime: hashed, another digest
    try setMtime(tmp.dir, "tree/old", .{ .nanoseconds = hour_ago.nanoseconds + std.time.ns_per_s });
    const h4, const d4 = try testDigest(ar, stamp, "check", in);
    try testing.expect(!std.mem.eql(u8, &h1, &h4));
    try testing.expect(std.mem.indexOf(u8, d4.why.items, "stat ") != null);
    // a cache bootgate cannot read counts as empty: both hashed, the same
    // digest
    try tmp.dir.writeFile(io, .{ .sub_path = "s/x.stamp.digests", .data = "bootgate digests 1\x00123\x00a\x009\x00" });
    const h5, const d5 = try testDigest(ar, stamp, "check", in);
    try testing.expectEqualStrings(&h4, &h5);
    try testing.expectEqual(@as(usize, 2), d5.hashed);
    try testing.expectEqual(@as(usize, 0), d5.old.count());
}

test "a path counts by its contents, not its name; one that is missing as missing" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const ar = arena.allocator();
    const io = testing.io;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(io, ".", ar);
    const stamp = try std.fmt.allocPrint(ar, "{s}/s/x.stamp", .{root});
    try tmp.dir.createDirPath(io, "s");
    for ([_][]const u8{ "o/1", "o/2" }) |o| {
        try tmp.dir.createDirPath(io, try std.fmt.allocPrint(ar, "{s}/lib/base", .{o}));
        try tmp.dir.writeFile(io, .{ .sub_path = try std.fmt.allocPrint(ar, "{s}/lib/base/DESCRIPTION", .{o}), .data = "Package: base\n" });
        try tmp.dir.writeFile(io, .{ .sub_path = try std.fmt.allocPrint(ar, "{s}/bootgate", .{o}), .data = "exe" });
    }
    const p = struct {
        fn f(a: std.mem.Allocator, r: []const u8, sub: []const u8) []const u8 {
            return std.fmt.allocPrint(a, "{s}/{s}", .{ r, sub }) catch unreachable;
        }
    }.f;
    const h1, _ = try testDigest(ar, stamp, "check", .{ .keys = &.{"k"}, .paths = &.{ p(ar, root, "o/1/lib"), p(ar, root, "o/1/bootgate") }, .dirs = &.{} });
    const h2, _ = try testDigest(ar, stamp, "check", .{ .keys = &.{"k"}, .paths = &.{ p(ar, root, "o/2/lib"), p(ar, root, "o/2/bootgate") }, .dirs = &.{} });
    try testing.expectEqualStrings(&h1, &h2);
    // a key is text, not a path's contents
    const h3, _ = try testDigest(ar, stamp, "check", .{ .keys = &.{ "k", p(ar, root, "o/1/lib") }, .paths = &.{p(ar, root, "o/1/bootgate")}, .dirs = &.{} });
    const h4, _ = try testDigest(ar, stamp, "check", .{ .keys = &.{ "k", p(ar, root, "o/2/lib") }, .paths = &.{p(ar, root, "o/1/bootgate")}, .dirs = &.{} });
    try testing.expect(!std.mem.eql(u8, &h3, &h4));
    // gone: no error, another digest
    const h5, _ = try testDigest(ar, stamp, "check", .{ .keys = &.{"k"}, .paths = &.{ p(ar, root, "o/9/lib"), p(ar, root, "o/1/bootgate") }, .dirs = &.{} });
    try testing.expect(!std.mem.eql(u8, &h1, &h5));
    // the command line: keys, then paths, then dirs
    const in = Inputs.parse(&.{ "k1", "k2", "--", "p", "--", "d1", "d2" }).?;
    try testing.expectEqual(@as(usize, 2), in.keys.len);
    try testing.expectEqualStrings("p", in.paths[0]);
    try testing.expectEqual(@as(usize, 2), in.dirs.len);
    try testing.expect(Inputs.parse(&.{ "k", "--", "d" }) == null);
}
