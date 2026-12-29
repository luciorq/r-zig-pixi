//! Tests of MSYS2's `.exe` rule (fsmode.exeFile; the rule is stated there). A program
//! built as `-o prog` is the file `prog.exe` on Windows, and every tool of MSYS2 finds
//! it by the name `prog`: unrtf's Makevars links `-o unrtf` and then runs
//! `cp -f unrtf ../inst/bin/`. What the tools do is in testdata/exe_win.cases (written
//! from probes of Git for Windows' MSYS2 tools on a real machine, run here through the
//! shell on Windows only); this file adds what a case file cannot say: the pure helpers
//! on every OS, "prog is not prog.exe" on linux and macOS, and the part that depends on a
//! real program (mv and ln give a program's new name `.exe`; a file with the name only
//! does not get it).
const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;
const testing = std.testing;
const applet = @import("applet.zig");
const fsmode = @import("fsmode.zig");
const fstest = @import("fstest.zig");

const is_win = builtin.os.tag == .windows;

test "exe_win's cases (Windows; the unix cases pin the contrary elsewhere)" {
    const sh = @import("sh.zig");
    const testtab = @import("sh_testtab.zig");
    try @import("casetest.zig").runTable(@embedFile("testdata/exe_win.cases"), &sh.run, &testtab.table);
}

test "longpath_win's cases (paths past MAX_PATH; Windows only)" {
    const sh = @import("sh.zig");
    const testtab = @import("sh_testtab.zig");
    try @import("casetest.zig").runTable(@embedFile("testdata/longpath_win.cases"), &sh.run, &testtab.table);
}

test "hasExe and withExe: any case of .exe, and nothing before it is not a name" {
    try testing.expect(fsmode.hasExe("prog.exe"));
    try testing.expect(fsmode.hasExe("C:\\x\\PROG.EXE"));
    try testing.expect(fsmode.hasExe("a.Exe"));
    try testing.expect(!fsmode.hasExe(".exe"));
    try testing.expect(!fsmode.hasExe("prog"));
    try testing.expect(!fsmode.hasExe("prog.exe.txt"));
    try testing.expect(!fsmode.hasExe(""));
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    try testing.expectEqualStrings("prog.exe", try fsmode.withExe(a, "prog"));
    try testing.expectEqualStrings("prog.EXE", try fsmode.withExe(a, "prog.EXE"));
    try testing.expectEqualStrings("n3.txt.exe", try fsmode.withExe(a, "n3.txt"));
    try testing.expectEqualStrings("n..exe", try fsmode.withExe(a, "n."));
}

test "exeFile: a path that names something, a directory, a trailing separator, . and .. stay" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    try tmp.dir.writeFile(io, .{ .sub_path = "prog.exe", .data = "MZxx" });
    try tmp.dir.writeFile(io, .{ .sub_path = "plain", .data = "p" });
    try tmp.dir.writeFile(io, .{ .sub_path = "plain.exe", .data = "e" });
    try tmp.dir.createDirPath(io, "dd.exe");
    try tmp.dir.createDirPath(io, "both");
    try tmp.dir.writeFile(io, .{ .sub_path = "both.exe", .data = "e" });
    try tmp.dir.createDirPath(io, "sub");
    try tmp.dir.writeFile(io, .{ .sub_path = "sub/tool.exe", .data = "e" });

    // names that name something, and the ones the rule never touches: the same everywhere
    for ([_][]const u8{ "plain", "prog.exe", "dd.exe", "both", "nothing", "", ".", "..", "prog/", "prog\\", "sub/", "dd", "prog.", "prog.exe.exe", "/dev/null" }) |p| {
        const r = fsmode.exeFile(io, a, tmp.dir, p);
        try testing.expect(!r.added);
        try testing.expectEqualStrings(p, r.path);
    }
    if (is_win) {
        // only on Windows is a missing name its .exe file, beside a path and in any case
        const r = fsmode.exeFile(io, a, tmp.dir, "prog");
        try testing.expect(r.added);
        try testing.expectEqualStrings("prog.exe", r.path);
        try testing.expectEqualStrings("sub/tool.exe", fsmode.exeFile(io, a, tmp.dir, "sub/tool").path);
        try testing.expectEqualStrings("sub\\tool.exe", fsmode.exeFile(io, a, tmp.dir, "sub\\tool").path);
        try testing.expectEqualStrings("./prog.exe", fsmode.exeFile(io, a, tmp.dir, "./prog").path);
        try testing.expectEqualStrings("PROG.exe", fsmode.exePath(io, a, tmp.dir, "PROG"));
    } else {
        // linux and macOS: "prog" is not "prog.exe", whatever is in the directory
        for ([_][]const u8{ "prog", "sub/tool", "./prog" }) |p| {
            const r = fsmode.exeFile(io, a, tmp.dir, p);
            try testing.expect(!r.added);
            try testing.expectEqualStrings(p, r.path);
        }
    }
}

test "on linux and macOS an applet does not find prog.exe by the name prog" {
    if (is_win) return error.SkipZigTest;
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "prog.exe", .data = "MZxx" });
    for ([_]struct { run: applet.Run, name: []const u8, args: []const []const u8 }{
        .{ .run = &@import("cat.zig").run, .name = "cat", .args = &.{"prog"} },
        .{ .run = &@import("cp.zig").run, .name = "cp", .args = &.{ "prog", "c1" } },
        .{ .run = &@import("mv.zig").run, .name = "mv", .args = &.{ "prog", "c1" } },
        .{ .run = &@import("rm.zig").run, .name = "rm", .args = &.{"prog"} },
        .{ .run = &@import("ls.zig").run, .name = "ls", .args = &.{"prog"} },
        .{ .run = &@import("stat.zig").run, .name = "stat", .args = &.{"prog"} },
        .{ .run = &@import("chmod.zig").run, .name = "chmod", .args = &.{ "755", "prog" } },
        .{ .run = &@import("ln.zig").run, .name = "ln", .args = &.{ "prog", "l1" } },
        .{ .run = &@import("wc.zig").run, .name = "wc", .args = &.{"prog"} },
        .{ .run = &@import("test.zig").run, .name = "test", .args = &.{ "-e", "prog" } },
        .{ .run = &@import("unlink.zig").run, .name = "unlink", .args = &.{"prog"} },
    }) |c| {
        const r = try fstest.run(a, tmp.dir, c.run, c.name, c.args, "");
        try testing.expect(r.status != 0);
    }
    // touch makes a new file prog, > redirections of the shell too
    _ = try fstest.run(a, tmp.dir, &@import("touch.zig").run, "touch", &.{"prog"}, "");
    _ = try tmp.dir.statFile(testing.io, "prog", .{});
    try testing.expectEqualStrings("MZxx", try tmp.dir.readFileAlloc(testing.io, "prog.exe", a, .unlimited));
}

/// A real program to copy: the system's own `whoami.exe`; null when there is none.
fn realProgram(io: Io, dir: Io.Dir, to: []const u8, arena: std.mem.Allocator) !bool {
    if (!is_win) return false;
    const data = Io.Dir.cwd().readFileAlloc(io, "C:\\Windows\\System32\\whoami.exe", arena, .unlimited) catch return false;
    try dir.writeFile(io, .{ .sub_path = to, .data = data });
    return true;
}

fn names(arena: std.mem.Allocator, dir: Io.Dir) ![]const u8 {
    var list: std.ArrayList([]const u8) = .empty;
    var d = try dir.openDir(testing.io, ".", .{ .iterate = true });
    defer d.close(testing.io);
    var it = d.iterate();
    while (try it.next(testing.io)) |e| try list.append(arena, try arena.dupe(u8, e.name));
    std.mem.sort([]const u8, list.items, {}, struct {
        fn less(_: void, x: []const u8, y: []const u8) bool {
            return std.mem.lessThan(u8, x, y);
        }
    }.less);
    return std.mem.join(arena, " ", list.items);
}

test "Windows: mv and ln give the new name of a real program .exe, a file that only has the name gets none" {
    if (!is_win) return error.SkipZigTest;
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    var tmp = testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    const io = testing.io;
    if (!try realProgram(io, tmp.dir, "real.exe", a)) return error.SkipZigTest;
    try tmp.dir.writeFile(io, .{ .sub_path = "fake.exe", .data = "MZxx" });
    const cp = &@import("cp.zig").run;
    const mv = &@import("mv.zig").run;
    const ln = &@import("ln.zig").run;
    const link = &@import("link.zig").run;
    // (kref, MSYS2: `cp real c1` c1.exe, `cp real.exe c2` c2; `mv real m1` m1.exe; `ln real l1` l1.exe,
    // `ln real.exe l2` l2.exe; a 4-byte "MZxx" file: cp as for a real one, mv m1 and ln l1 without .exe)
    for ([_][]const []const u8{
        &.{ "cp", "real", "c1" },
        &.{ "cp", "real.exe", "c2" },
        &.{ "cp", "fake", "c3" },
        &.{ "ln", "real", "l1" },
        &.{ "ln", "real.exe", "l2" },
        &.{ "ln", "real.exe", "l3.txt" },
        &.{ "ln", "fake", "l4" },
        &.{ "ln", "fake.exe", "l5" },
        &.{ "link", "real.exe", "l6" },
        &.{ "cp", "real.exe", "r1.exe" },
        &.{ "cp", "real.exe", "r2.exe" },
        &.{ "cp", "fake.exe", "f1.exe" },
        &.{ "cp", "fake.exe", "f2.exe" },
        &.{ "mv", "r1", "m1" },
        &.{ "mv", "r2.exe", "m2" },
        &.{ "mv", "f1", "m3" },
        &.{ "mv", "f2.exe", "m4" },
    }) |argv| {
        const f: applet.Run = if (std.mem.eql(u8, argv[0], "cp")) cp else if (std.mem.eql(u8, argv[0], "mv")) mv else if (std.mem.eql(u8, argv[0], "ln")) ln else link;
        const r = try fstest.run(a, tmp.dir, f, argv[0], argv[1..], "");
        if (r.status != 0) std.debug.print("{s} {s} {s}: status {d}: {s}\n", .{ argv[0], argv[1], argv[2], r.status, r.err });
        try testing.expectEqual(@as(u8, 0), r.status);
    }
    try testing.expectEqualStrings("c1.exe c2 c3.exe fake.exe l1.exe l2.exe l3.txt.exe l4 l5 l6.exe m1.exe m2 m3 m4 real.exe", try names(a, tmp.dir));
}

test "Windows: the destination that exists as dest.exe is the one written, and prog beside a directory prog" {
    if (!is_win) return error.SkipZigTest;
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    var tmp = testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    const io = testing.io;
    try tmp.dir.writeFile(io, .{ .sub_path = "prog.exe", .data = "MZxx" });
    try tmp.dir.writeFile(io, .{ .sub_path = "ex.exe", .data = "z" });
    const r = try fstest.run(a, tmp.dir, &@import("cp.zig").run, "cp", &.{ "prog.exe", "ex" }, "");
    try testing.expectEqual(@as(u8, 0), r.status);
    try testing.expectEqualStrings("MZxx", try tmp.dir.readFileAlloc(io, "ex.exe", a, .unlimited));
    try testing.expectEqualStrings("ex.exe prog.exe", try names(a, tmp.dir));
}
