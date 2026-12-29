//! Windows tests of the file applets (cp, mv, rm, mkdir, rmdir, ln, link,
//! unlink, touch, install and the libraries under them): what each does
//! where there are no unix modes, no symbolic links (they need a privilege
//! most users lack, so no test makes one) and paths may use both
//! separators. Every test skips elsewhere; the unix behaviour is pinned by
//! the .cases files and the tests in the applets' own files.
//!
//! What "mode" means on Windows is the read-only attribute: a file is 0444
//! when it has it and 0666 when not (see fsmode.zig), and a directory is
//! 0777 (its attribute is never changed).
const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;
const testing = std.testing;
const applet = @import("applet.zig");
const fsmode = @import("fsmode.zig");
const fstest = @import("fstest.zig");

const is_win = builtin.os.tag == .windows;

const Env = struct {
    arena_state: std.heap.ArenaAllocator,
    tmp: testing.TmpDir,

    fn init(e: *Env) void {
        e.arena_state = .init(testing.allocator);
        e.tmp = testing.tmpDir(.{ .iterate = true });
    }

    /// The temporary directory is cleaned up even when a test leaves a read-only file in it.
    fn deinit(e: *Env) void {
        e.relax(".");
        e.tmp.cleanup();
        e.arena_state.deinit();
    }

    fn relax(e: *Env, path: []const u8) void {
        const ar = e.arena_state.allocator();
        var d = e.tmp.dir.openDir(testing.io, path, .{ .iterate = true }) catch return;
        defer d.close(testing.io);
        var it = d.iterate();
        while (it.next(testing.io) catch null) |ent| {
            const sub = if (std.mem.eql(u8, path, ".")) ar.dupe(u8, ent.name) catch return else std.fmt.allocPrint(ar, "{s}/{s}", .{ path, ent.name }) catch return;
            if (ent.kind == .directory) e.relax(sub) else fsmode.setPermsAt(testing.io, e.tmp.dir, sub, 0o666) catch {};
        }
    }

    fn arena(e: *Env) std.mem.Allocator {
        return e.arena_state.allocator();
    }

    fn go(e: *Env, run_fn: applet.Run, name: []const u8, args: []const []const u8) !fstest.Result {
        return fstest.run(e.arena(), e.tmp.dir, run_fn, name, args, "");
    }

    fn put(e: *Env, path: []const u8, data: []const u8) !void {
        if (std.fs.path.dirname(path)) |p| try e.tmp.dir.createDirPath(testing.io, p);
        try e.tmp.dir.writeFile(testing.io, .{ .sub_path = path, .data = data });
    }

    fn readOnly(e: *Env, path: []const u8) !bool {
        return try fsmode.winAttrs(testing.io, e.arena(), e.tmp.dir, path) & 1 != 0;
    }

    fn text(e: *Env, path: []const u8) ![]u8 {
        return e.tmp.dir.readFileAlloc(testing.io, path, e.arena(), .unlimited);
    }

    fn exists(e: *Env, path: []const u8) bool {
        return if (e.tmp.dir.statFile(testing.io, path, .{ .follow_symlinks = false })) |_| true else |_| false;
    }
};

/// The applet's exit status is `want`; the message it printed is shown when not.
fn status(r: fstest.Result, want: u8) !void {
    if (r.status == want) return;
    std.debug.print("exit status {d}, wanted {d}; stderr: {s}\n", .{ r.status, want, r.err });
    return error.TestUnexpectedResult;
}

const cp = @import("cp.zig").run;
const mv = @import("mv.zig").run;
const rm = @import("rm.zig").run;
const mkdir = @import("mkdir.zig").run;
const rmdir = @import("rmdir.zig").run;
const ln = @import("ln.zig").run;
const link = @import("link.zig").run;
const unlink = @import("unlink.zig").run;
const touch = @import("touch.zig").run;
const install = @import("install.zig").run;

test "rm removes a read-only file, alone and in a tree" {
    if (!is_win) return error.SkipZigTest;
    var e: Env = undefined;
    e.init();
    defer e.deinit();
    try e.put("ro", "R");
    try fsmode.setPermsAt(testing.io, e.tmp.dir, "ro", 0o444);
    try testing.expect(try e.readOnly("ro"));
    var r = try e.go(rm, "rm", &.{"ro"});
    try status(r, 0);
    try testing.expect(!e.exists("ro"));
    try e.put("t/u/f", "F");
    try fsmode.setPermsAt(testing.io, e.tmp.dir, "t/u/f", 0o444);
    r = try e.go(rm, "rm", &.{ "-rv", "t" });
    try status(r, 0);
    try testing.expectEqualStrings("removed 't/u/f'\nremoved directory 't/u'\nremoved directory 't'\n", r.out);
    try testing.expect(!e.exists("t"));
    // both separators in an operand; the message shows it as given
    try e.put("d/x", "x");
    r = try e.go(rm, "rm", &.{ "-v", "d\\x" });
    try testing.expectEqualStrings("removed 'd\\x'\n", r.out);
    // a name with a trailing separator of either kind is a directory
    r = try e.go(rm, "rm", &.{"d\\"});
    try status(r, 1);
    r = try e.go(rm, "rm", &.{ "-r", "d\\" });
    try status(r, 0);
    try testing.expect(!e.exists("d"));
    // the root of a drive is refused with -r, however it is written
    for ([_][]const u8{ "\\", "/", "C:\\", "c:/" }) |root| {
        r = try e.go(rm, "rm", &.{ "-rf", root });
        try status(r, 1);
    }
}

test "unlink, rmdir and mkdir take both separators" {
    if (!is_win) return error.SkipZigTest;
    var e: Env = undefined;
    e.init();
    defer e.deinit();
    var r = try e.go(mkdir, "mkdir", &.{ "-p", "a\\b/c\\d" });
    try status(r, 0);
    try testing.expect(e.exists("a/b/c/d"));
    r = try e.go(mkdir, "mkdir", &.{ "-v", "a\\b\\e" });
    try testing.expectEqualStrings("mkdir: created directory 'a\\b\\e'\n", r.out);
    // -m is read and checked, and has no effect
    r = try e.go(mkdir, "mkdir", &.{ "-m", "700", "m" });
    try status(r, 0);
    r = try e.go(mkdir, "mkdir", &.{ "-m", "9", "m2" });
    try status(r, 1);
    try e.put("a/f", "F");
    r = try e.go(unlink, "unlink", &.{"a\\f"});
    try status(r, 0);
    try testing.expect(!e.exists("a/f"));
    r = try e.go(unlink, "unlink", &.{"a"});
    try status(r, 1);
    r = try e.go(rmdir, "rmdir", &.{"a\\b\\e"});
    try status(r, 0);
    r = try e.go(rmdir, "rmdir", &.{ "-p", "a\\b/c\\d" });
    try status(r, 0);
    try testing.expect(!e.exists("a"));
    // an empty name is an error
    r = try e.go(mkdir, "mkdir", &.{""});
    try status(r, 1);
    r = try e.go(rmdir, "rmdir", &.{""});
    try status(r, 1);
    r = try e.go(unlink, "unlink", &.{""});
    try status(r, 1);
}

test "link and ln make hard links; ln -s says why it cannot when the OS refuses" {
    if (!is_win) return error.SkipZigTest;
    var e: Env = undefined;
    e.init();
    defer e.deinit();
    try e.put("a", "A");
    var r = try e.go(link, "link", &.{ "a", "b" });
    try status(r, 0);
    try testing.expectEqualStrings("A", try e.text("b"));
    // one file: a write through one name shows in the other
    try e.tmp.dir.writeFile(testing.io, .{ .sub_path = "a", .data = "A2" });
    try testing.expectEqualStrings("A2", try e.text("b"));
    try testing.expectEqual(@as(std.Io.File.NLink, 2), (try e.tmp.dir.statFile(testing.io, "b", .{})).nlink);
    // an existing name, a name with a separator at the end, a missing source, an empty name, a directory
    r = try e.go(link, "link", &.{ "a", "b" });
    try status(r, 1);
    r = try e.go(link, "link", &.{ "a", "c/" });
    try status(r, 1);
    r = try e.go(link, "link", &.{ "a", "c\\" });
    try status(r, 1);
    r = try e.go(link, "link", &.{ "nosuch", "c" });
    try status(r, 1);
    r = try e.go(link, "link", &.{ "", "c" });
    try status(r, 1);
    r = try e.go(link, "link", &.{ "a", "" });
    try status(r, 1);
    try e.tmp.dir.createDirPath(testing.io, "d");
    r = try e.go(link, "link", &.{ "d", "d2" });
    try status(r, 1);
    try testing.expect(!e.exists("d2"));
    // ln: into a directory, with -f, -v, both separators
    r = try e.go(ln, "ln", &.{ "a", "d" });
    try status(r, 0);
    try testing.expectEqualStrings("A2", try e.text("d/a"));
    r = try e.go(ln, "ln", &.{ "-v", "a", "d\\h" });
    try testing.expectEqualStrings("'d\\h' => 'a'\n", r.out);
    r = try e.go(ln, "ln", &.{ "a", "d\\h" });
    try status(r, 1);
    try e.tmp.dir.writeFile(testing.io, .{ .sub_path = "other", .data = "O" });
    r = try e.go(ln, "ln", &.{ "-f", "other", "d\\h" });
    try status(r, 0);
    try testing.expectEqualStrings("O", try e.text("d/h"));
    try testing.expectEqualStrings("A2", try e.text("a"));
    r = try e.go(ln, "ln", &.{ "-t", "d", "other", "b" });
    try status(r, 0);
    try testing.expect(e.exists("d/other") and e.exists("d/b"));
    // a hard link of a directory is refused
    r = try e.go(ln, "ln", &.{ "d", "d3" });
    try status(r, 1);
    // a symbolic link either works (a privileged user) or fails with a message and status 1; never a crash
    r = try e.go(ln, "ln", &.{ "-s", "a", "sym" });
    try testing.expect(r.status == 0 or (r.status == 1 and r.err.len > 0));
    if (r.status == 0) try e.tmp.dir.deleteFile(testing.io, "sym");
}

test "cp keeps the read-only attribute of the source, -f replaces a read-only destination, -p keeps times" {
    if (!is_win) return error.SkipZigTest;
    var e: Env = undefined;
    e.init();
    defer e.deinit();
    try e.put("a", "A");
    try e.put("ro", "R");
    try fsmode.setPermsAt(testing.io, e.tmp.dir, "ro", 0o444);
    var r = try e.go(cp, "cp", &.{ "ro", "ro2" });
    try status(r, 0);
    try testing.expect(try e.readOnly("ro2"));
    try testing.expectEqualStrings("R", try e.text("ro2"));
    r = try e.go(cp, "cp", &.{ "a", "a2" });
    try testing.expect(!try e.readOnly("a2"));
    // onto a read-only file: refused, and with -f it is replaced
    r = try e.go(cp, "cp", &.{ "a", "ro2" });
    try status(r, 1);
    try testing.expectEqualStrings("R", try e.text("ro2"));
    r = try e.go(cp, "cp", &.{ "-f", "a", "ro2" });
    try status(r, 0);
    try testing.expectEqualStrings("A", try e.text("ro2"));
    // -p: the times (of a read-only file too) and the attribute
    const io = testing.io;
    const t1: Io.File.SetTimestamp = .{ .new = .{ .nanoseconds = 1709212455 * std.time.ns_per_s } };
    var ctx_env: std.process.Environ.Map = .init(e.arena());
    var in: Io.Reader = .fixed("");
    var out: Io.Writer.Allocating = .init(e.arena());
    var ctx: applet.Ctx = .{ .io = io, .arena = e.arena(), .env = &ctx_env, .name = "t", .in = &in, .out = &out.writer, .err = &out.writer, .cwd = e.tmp.dir };
    try fsmode.setTimes(&ctx, "ro", t1, t1, true);
    r = try e.go(cp, "cp", &.{ "-p", "ro", "rop" });
    try status(r, 0);
    try testing.expect(try e.readOnly("rop"));
    const st = try e.tmp.dir.statFile(io, "rop", .{});
    try testing.expectEqual(@as(i96, 1709212455 * std.time.ns_per_s), st.mtime.nanoseconds);
    // a tree, with both separators, /dev/null as an empty source, -v shows the names as made
    try e.put("t/sub/f", "F");
    r = try e.go(cp, "cp", &.{ "-rv", "t", "t2" });
    try status(r, 0);
    try testing.expectEqualStrings("'t' -> 't2'\n't/sub' -> 't2/sub'\n't/sub/f' -> 't2/sub/f'\n", r.out);
    try testing.expectEqualStrings("F", try e.text("t2/sub/f"));
    r = try e.go(cp, "cp", &.{ "a", "t\\sub" });
    try testing.expectEqualStrings("A", try e.text("t/sub/a"));
    r = try e.go(cp, "cp", &.{ "/dev/null", "empty" });
    try status(r, 0);
    try testing.expectEqualStrings("", try e.text("empty"));
    // a directory into itself is refused
    r = try e.go(cp, "cp", &.{ "-r", "t", "t\\sub\\x" });
    try status(r, 1);
    // the same file under two spellings
    r = try e.go(cp, "cp", &.{ "a", ".\\a" });
    try status(r, 1);
}

test "mv renames over a file, replaces a read-only one, and moves trees with both separators" {
    if (!is_win) return error.SkipZigTest;
    var e: Env = undefined;
    e.init();
    defer e.deinit();
    try e.put("a", "A");
    try e.put("b", "B");
    var r = try e.go(mv, "mv", &.{ "a", "b" });
    try status(r, 0);
    try testing.expectEqualStrings("A", try e.text("b"));
    try testing.expect(!e.exists("a"));
    try e.put("a", "A2");
    try fsmode.setPermsAt(testing.io, e.tmp.dir, "a", 0o444);
    r = try e.go(mv, "mv", &.{ "a", "c" });
    try status(r, 0);
    try testing.expect(try e.readOnly("c")); // the attribute goes with the file
    try e.put("d/x/y", "Y");
    r = try e.go(mv, "mv", &.{ "-v", "d\\x", "z" });
    try testing.expectEqualStrings("renamed 'd\\x' -> 'z'\n", r.out);
    try testing.expectEqualStrings("Y", try e.text("z/y"));
    r = try e.go(mv, "mv", &.{ "b", "nodir\\", "d" }); // a missing source among the others: the rest is still moved
    try status(r, 1);
    try testing.expect(e.exists("d/b"));
    try e.put("b", "A");
    r = try e.go(mv, "mv", &.{ "b", "d" });
    try status(r, 0);
    try testing.expectEqualStrings("A", try e.text("d/b"));
    // a directory into itself, a missing source, a file with a trailing separator
    r = try e.go(mv, "mv", &.{ "z", "z\\w" });
    try status(r, 1);
    r = try e.go(mv, "mv", &.{ "nosuch", "q" });
    try status(r, 1);
    r = try e.go(mv, "mv", &.{ "d\\b", "q\\" });
    try status(r, 1);
    try testing.expect(e.exists("d/b"));
}

test "touch sets the times of a file, a read-only file and a directory; install -m is the attribute" {
    if (!is_win) return error.SkipZigTest;
    var e: Env = undefined;
    e.init();
    defer e.deinit();
    const io = testing.io;
    try e.put("f", "F");
    try e.put("ro", "R");
    try fsmode.setPermsAt(io, e.tmp.dir, "ro", 0o444);
    try e.tmp.dir.createDirPath(io, "d");
    var r = try e.go(touch, "touch", &.{ "-d", "@1709212455", "f", "ro", "d" });
    try status(r, 0);
    for ([_][]const u8{ "f", "ro", "d" }) |p| {
        const st = try e.tmp.dir.statFile(io, p, .{});
        try testing.expectEqual(@as(i96, 1709212455 * std.time.ns_per_s), st.mtime.nanoseconds);
    }
    try testing.expect(try e.readOnly("ro")); // still read-only
    // -a alone leaves the modification time; a new file; -c does not make one; -r takes another file's times
    r = try e.go(touch, "touch", &.{ "-a", "-d", "@100", "f" });
    try status(r, 0);
    try testing.expectEqual(@as(i96, 1709212455 * std.time.ns_per_s), (try e.tmp.dir.statFile(io, "f", .{})).mtime.nanoseconds);
    r = try e.go(touch, "touch", &.{"new\\n"});
    try status(r, 1); // the directory "new" is not there
    r = try e.go(touch, "touch", &.{ "-c", "nope" });
    try status(r, 0);
    try testing.expect(!e.exists("nope"));
    r = try e.go(touch, "touch", &.{ "-r", "f", "g" });
    try status(r, 0);
    try testing.expectEqual(@as(i96, 1709212455 * std.time.ns_per_s), (try e.tmp.dir.statFile(io, "g", .{})).mtime.nanoseconds);
    // install: -m 444 makes a read-only file, -m 755 a writable one; -d makes directories with both separators; -D the parents
    r = try e.go(install, "install", &.{ "-m", "444", "f", "i1" });
    try status(r, 0);
    try testing.expect(try e.readOnly("i1"));
    r = try e.go(install, "install", &.{ "-m", "755", "f", "i1" }); // replaces the read-only file
    try status(r, 0);
    try testing.expect(!try e.readOnly("i1"));
    r = try e.go(install, "install", &.{ "-d", "x\\y/z" });
    try status(r, 0);
    try testing.expect(e.exists("x/y/z"));
    r = try e.go(install, "install", &.{ "-D", "f", "p\\q\\f2" });
    try status(r, 0);
    try testing.expectEqualStrings("F", try e.text("p/q/f2"));
    r = try e.go(install, "install", &.{ "-Cv", "f", "p\\q\\f2" });
    try status(r, 0);
}
