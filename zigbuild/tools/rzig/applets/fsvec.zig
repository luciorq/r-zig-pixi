//! Vector tests for the file applets and their shared code (fscopy.zig,
//! fsremove.zig, fsmode.zig): each vector is a small tree, one command line
//! and what the reference tool left behind (its exit status, its standard
//! output and the whole tree: names, kinds, modes, link counts, contents,
//! and the target of a link). The expectations in testdata/vec_*.txt were
//! recorded from the build host's tool (GNU cp, mv and rm 9.7; uutils for
//! mkdir, rmdir, ln, link, unlink, touch, chmod and install) under umask 022
//! with `scripts/vec.py`-style generators, and the few that differ on purpose
//! are marked in their title (`hand:`) and written by hand.
//!
//! The file, a block per vector:
//!
//!     == title
//!     + d NAME             a directory (parents are made)
//!     + f NAME TEXT        a file holding TEXT (the rest of the line)
//!     + F NAME HEX         a file holding the bytes HEX
//!     + l NAME TARGET      a symbolic link
//!     + h NAME EXISTING    a hard link
//!     + m NAME OCTAL       chmod
//!     + t NAME SECONDS     modification time (the tree then shows times)
//!     $ WORD<TAB>WORD...   the command: the applet's name and arguments
//!     ? N                  the exit status
//!     O HEX                standard output
//!     T NAME<TAB>KIND<TAB>MODE<TAB>NLINK<TAB>HEX[<TAB>MTIME]  an entry of the tree afterwards
//!
//! KIND is f, d, l or o; MODE is octal (`-` for a link); HEX is the file's
//! bytes or a link's target. std only; unix only (the tests skip elsewhere
//! and when the user is root, as root ignores permissions).
const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;
const applet = @import("applet.zig");
const fsmode = @import("fsmode.zig");
const fstest = @import("fstest.zig");

const table = [_]applet.Entry{
    .{ .name = "cp", .run = &@import("cp.zig").run },
    .{ .name = "mv", .run = &@import("mv.zig").run },
    .{ .name = "rm", .run = &@import("rm.zig").run },
    .{ .name = "mkdir", .run = &@import("mkdir.zig").run },
    .{ .name = "rmdir", .run = &@import("rmdir.zig").run },
    .{ .name = "ln", .run = &@import("ln.zig").run },
    .{ .name = "link", .run = &@import("link.zig").run },
    .{ .name = "unlink", .run = &@import("unlink.zig").run },
    .{ .name = "touch", .run = &@import("touch.zig").run },
    .{ .name = "chmod", .run = &@import("chmod.zig").run },
    .{ .name = "install", .run = &@import("install.zig").run },
};

fn hex(arena: std.mem.Allocator, bytes: []const u8) ![]const u8 {
    const digits = "0123456789abcdef";
    const out = try arena.alloc(u8, bytes.len * 2);
    for (bytes, 0..) |b, i| {
        out[i * 2] = digits[b >> 4];
        out[i * 2 + 1] = digits[b & 15];
    }
    return out;
}

fn unhex(arena: std.mem.Allocator, text: []const u8) ![]u8 {
    const out = try arena.alloc(u8, text.len / 2);
    for (out, 0..) |*b, i| b.* = try std.fmt.parseInt(u8, text[i * 2 .. i * 2 + 2], 16);
    return out;
}

fn lessPath(_: void, a: []const u8, b: []const u8) bool {
    return std.mem.lessThan(u8, a, b);
}

/// Every name below `dir` (not `dir` itself), as paths relative to it.
fn names(arena: std.mem.Allocator, dir: Io.Dir, prefix: []const u8, out: *std.ArrayList([]const u8)) !void {
    var d = dir.openDir(std.testing.io, if (prefix.len == 0) "." else prefix, .{ .iterate = true, .follow_symlinks = false }) catch return;
    defer d.close(std.testing.io);
    var it = d.iterate();
    while (try it.next(std.testing.io)) |e| {
        const path = if (prefix.len == 0) try arena.dupe(u8, e.name) else try std.fs.path.join(arena, &.{ prefix, e.name });
        try out.append(arena, path);
        if (e.kind == .directory) try names(arena, dir, path, out);
    }
}

/// The tree below `dir` as the T lines of a vector.
fn snapshot(arena: std.mem.Allocator, dir: Io.Dir, with_times: bool) ![]const u8 {
    const io = std.testing.io;
    var all: std.ArrayList([]const u8) = .empty;
    try names(arena, dir, "", &all);
    std.mem.sort([]const u8, all.items, {}, lessPath);
    var out: std.Io.Writer.Allocating = .init(arena);
    const w = &out.writer;
    for (all.items) |path| {
        const st = try dir.statFile(io, path, .{ .follow_symlinks = false });
        switch (st.kind) {
            .sym_link => {
                var buf: [4096]u8 = undefined;
                const n = try dir.readLink(io, path, &buf);
                try w.print("T {s}\tl\t-\t1\t{s}", .{ path, try hex(arena, buf[0..n]) });
            },
            .directory => try w.print("T {s}\td\t{o}\t1\t", .{ path, st.permissions.toMode() & 0o7777 }),
            .file => {
                const data = dir.readFileAlloc(io, path, arena, .unlimited) catch "";
                try w.print("T {s}\tf\t{o}\t{d}\t{s}", .{ path, st.permissions.toMode() & 0o7777, st.nlink, try hex(arena, data) });
            },
            else => try w.print("T {s}\to\t{o}\t{d}\t", .{ path, st.permissions.toMode() & 0o7777, st.nlink }),
        }
        if (with_times and st.kind != .directory and st.kind != .sym_link) try w.print("\t{d}", .{@divFloor(st.mtime.nanoseconds, 1_000_000_000)});
        try w.writeByte('\n');
    }
    return out.written();
}

/// Gives every directory below `dir` back its permissions, so that the
/// temporary tree can be deleted.
fn relax(arena: std.mem.Allocator, dir: Io.Dir, prefix: []const u8) void {
    const io = std.testing.io;
    if (prefix.len != 0) fsmode.setPermsAt(io, dir, prefix, 0o755) catch return;
    var d = dir.openDir(io, if (prefix.len == 0) "." else prefix, .{ .iterate = true, .follow_symlinks = false }) catch return;
    defer d.close(io);
    var it = d.iterate();
    while (it.next(io) catch null) |e| {
        if (e.kind != .directory) continue;
        const path = if (prefix.len == 0) arena.dupe(u8, e.name) catch return else std.fs.path.join(arena, &.{ prefix, e.name }) catch return;
        relax(arena, dir, path);
    }
}

pub const Failure = error{VectorFailed};

/// Prints the first line where the two trees differ.
fn firstDifference(want: []const u8, got: []const u8) void {
    var w = std.mem.splitScalar(u8, want, '\n');
    var g = std.mem.splitScalar(u8, got, '\n');
    while (true) {
        const a = w.next();
        const b = g.next();
        if (a == null and b == null) return;
        if (a != null and b != null and std.mem.eql(u8, a.?, b.?)) continue;
        std.debug.print("\n    tree want '{s}'\n         got  '{s}'", .{ a orelse "(end)", b orelse "(end)" });
        return;
    }
}

/// Runs every vector of `text`; the number run. Prints each one that fails.
pub fn run(gpa: std.mem.Allocator, text: []const u8) !usize {
    if (builtin.os.tag == .windows or builtin.os.tag == .wasi) return error.SkipZigTest;
    if (fsmode.euid()) |e| if (e == 0) return error.SkipZigTest;
    const io = std.testing.io;
    const old_mask = fsmode.setUmask(0o022);
    defer _ = fsmode.setUmask(old_mask);
    var failures: usize = 0;
    var count: usize = 0;
    var blocks = std.mem.splitSequence(u8, text, "\n== ");
    _ = blocks.next(); // the header
    while (blocks.next()) |block| {
        var arena_state: std.heap.ArenaAllocator = .init(gpa);
        defer arena_state.deinit();
        const arena = arena_state.allocator();
        var lines = std.mem.splitScalar(u8, block, '\n');
        const title = lines.next().?;
        var tmp = std.testing.tmpDir(.{ .iterate = true });
        defer tmp.cleanup();
        defer relax(arena, tmp.dir, "");
        var cmd: []const []const u8 = &.{};
        var want_status: u8 = 0;
        var want_out: []const u8 = "";
        var want_tree: std.Io.Writer.Allocating = .init(arena);
        var with_times = false;
        var setup_failed = false;
        var parsed: std.ArrayList([]const u8) = .empty;
        while (lines.next()) |line| {
            if (line.len == 0) continue;
            if (line.len >= 2 and line[0] == '+' and line[1] == ' ') {
                const op = line[2..];
                const kind = op[0];
                var f = std.mem.splitScalar(u8, op[2..], ' ');
                const name = f.next().?;
                const rest = f.rest();
                if (std.fs.path.dirname(name)) |parent| try tmp.dir.createDirPath(io, parent);
                switch (kind) {
                    'd' => tmp.dir.createDirPath(io, name) catch {
                        setup_failed = true;
                    },
                    'f' => try tmp.dir.writeFile(io, .{ .sub_path = name, .data = rest }),
                    'F' => try tmp.dir.writeFile(io, .{ .sub_path = name, .data = try unhex(arena, rest) }),
                    'l' => try tmp.dir.symLink(io, rest, name, .{}),
                    'h' => try tmp.dir.hardLink(rest, tmp.dir, name, io, .{}),
                    'm' => try fsmode.setPermsAt(io, tmp.dir, name, try std.fmt.parseInt(std.posix.mode_t, rest, 8)),
                    't' => {
                        with_times = true;
                        const secs = try std.fmt.parseInt(i64, rest, 10);
                        try tmp.dir.setTimestamps(io, name, .{ .modify_timestamp = .{ .new = .{ .nanoseconds = @as(i96, secs) * 1_000_000_000 } } });
                    },
                    else => return error.BadVectorFile,
                }
            } else if (line[0] == '$') {
                var w = std.mem.splitScalar(u8, line[2..], '\t');
                while (w.next()) |word| try parsed.append(arena, word);
                cmd = parsed.items;
            } else if (line[0] == '?') {
                want_status = try std.fmt.parseInt(u8, line[2..], 10);
            } else if (line[0] == 'O') {
                want_out = if (line.len > 2) try unhex(arena, line[2..]) else "";
            } else if (line[0] == 'T') {
                if (std.mem.count(u8, line, "\t") == 5) with_times = true;
                try want_tree.writer.print("{s}\n", .{line});
            } else return error.BadVectorFile;
        }
        count += 1;
        if (setup_failed or cmd.len == 0) return error.BadVectorFile;
        var entry: ?applet.Entry = null;
        for (table) |e| if (std.mem.eql(u8, e.name, cmd[0])) {
            entry = e;
        };
        const r = try fstest.run(arena, tmp.dir, entry.?.run, cmd[0], cmd[1..], "");
        const got_tree = try snapshot(arena, tmp.dir, with_times);
        const ok = r.status == want_status and std.mem.eql(u8, r.out, want_out) and std.mem.eql(u8, got_tree, want_tree.written());
        if (!ok) {
            failures += 1;
            std.debug.print("\nvector '{s}': {s}", .{ title, cmd[0] });
            for (cmd[1..]) |a| std.debug.print(" '{s}'", .{a});
            if (r.status != want_status) std.debug.print("  status want {d} got {d}", .{ want_status, r.status });
            if (!std.mem.eql(u8, r.out, want_out)) std.debug.print("  stdout want '{s}' got '{s}'", .{ want_out, r.out });
            if (!std.mem.eql(u8, got_tree, want_tree.written())) firstDifference(want_tree.written(), got_tree);
        }
    }
    if (failures > 0) {
        std.debug.print("\n{d} of {d} vectors failed\n", .{ failures, count });
        return error.VectorFailed;
    }
    return count;
}

test "fscopy vectors: cp over trees, links, modes and options" {
    const n = try run(std.testing.allocator, @embedFile("testdata/vec_cp.txt"));
    try std.testing.expect(n >= 80);
}

test "fsremove vectors: rm over trees, links, modes and options" {
    const n = try run(std.testing.allocator, @embedFile("testdata/vec_rm.txt"));
    try std.testing.expect(n >= 80);
}

test "fsmode vectors: chmod, mkdir -m and install -m over modes" {
    const n = try run(std.testing.allocator, @embedFile("testdata/vec_mode.txt"));
    try std.testing.expect(n >= 80);
}

test "the other file applets over small trees" {
    const n = try run(std.testing.allocator, @embedFile("testdata/vec_misc.txt"));
    try std.testing.expect(n >= 60);
}

test "options added in the second pass: --reference, --time, -sr onto missing names, links on the command line" {
    const n = try run(std.testing.allocator, @embedFile("testdata/vec_extra.txt"));
    try std.testing.expect(n >= 25);
}
