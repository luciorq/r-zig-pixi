//! rm: remove files, and with -r directory trees (POSIX.1-2024 rm). The
//! work is fsremove.zig's.
//!
//! Options: -f (a missing file is not an error, and no operand is not
//! either), -r -R (recurse), -i (accepted, never asks: there is no
//! terminal), -d (an empty directory too), -v (prints `removed 'x'` and
//! `removed directory 'x'` on stdout); long forms --force --recursive
//! --interactive (without a value) --dir --verbose --preserve-root.
//! `.` and `..` as the last part of an operand, and `/` (or a drive's
//! root) under -r, are refused: `refusing to remove ...`, status 1. A
//! symbolic link is removed, never followed; `link/` with a slash is an
//! error ("Not a directory") as it is for GNU, and so is `file/` unless -f
//! is given (then it is skipped quietly, as GNU does). Any other option (-I, -x,
//! --no-preserve-root, --one-file-system, ...) is exit status 2. A
//! directory without -r or -d is an error. Status 1 when anything could
//! not be removed, the rest still being tried; no operand is status 2
//! unless -f is given. Windows: a file with the read-only attribute loses
//! it and is removed, as a unix unlink does not care for the file's mode.
//!
//! Windows, MSYS2's `.exe` rule (fsmode.exeFile, one function for every applet): `rm prog` removes
//!   `prog.exe` when nothing is called `prog`, and says `prog`. Linux and macOS: `prog` is never `prog.exe`.
const std = @import("std");
const builtin = @import("builtin");
const applet = @import("applet.zig");
const opts = @import("opts.zig");
const fsremove = @import("fsremove.zig");

const longs = [_]opts.Long{
    .{ .name = "force", .short = 'f' },
    .{ .name = "recursive", .short = 'R' },
    .{ .name = "interactive", .short = 'i' },
    .{ .name = "dir", .short = 'd' },
    .{ .name = "verbose", .short = 'v' },
    .{ .name = "preserve-root" },
};

pub fn run(ctx: *applet.Ctx, args: []const []const u8) anyerror!u8 {
    var p: opts.Parser = .{ .args = args, .shorts = "frRidv", .longs = &longs, .permute = true };
    var force = false;
    var recursive = false;
    var dir_ok = false;
    var verbose = false;
    while (p.next(ctx.arena) catch |e| return p.report(ctx, e)) |o| switch (o.short) {
        'f' => force = true,
        'r', 'R' => recursive = true,
        'i' => {},
        'd' => dir_ok = true,
        'v' => verbose = true,
        0 => {}, // --preserve-root: what we always do
        else => unreachable,
    };
    const operands = p.rest();
    if (operands.len == 0) {
        if (force) return 0;
        return ctx.usage("missing operand", .{});
    }
    var r: fsremove.Remover = .{ .ctx = ctx, .verbose = verbose };
    for (operands) |operand| {
        const seps = "/\\";
        const trimmed = std.mem.trimEnd(u8, operand, if (builtin.os.tag == .windows) seps else "/");
        const had_sep = trimmed.len != operand.len;
        // all slashes is the root; "C:\" a drive's
        const is_root = operand.len > 0 and (trimmed.len == 0 or (builtin.os.tag == .windows and trimmed.len == 2 and trimmed[1] == ':' and had_sep));
        const path0 = if (trimmed.len == 0 and operand.len > 0) operand else trimmed;
        // Windows: `rm prog` removes `prog.exe` when that is all there is (fsmode.exeFile), and says `prog`
        const path = if (had_sep) path0 else ctx.exe(path0);
        r.label = if (path.ptr != path0.ptr) operand else null;
        if (is_root and recursive) {
            ctx.warn("it is dangerous to operate recursively on '{s}'", .{operand});
            ctx.warn("(rm does not take --no-preserve-root)", .{});
            r.status = 1;
            continue;
        }
        const st = (if (operand.len == 0) error.FileNotFound else ctx.cwd.statFile(ctx.io, path, .{ .follow_symlinks = false })) catch |e| {
            switch (e) {
                error.FileNotFound, error.NotDir, error.BadPathName => if (force) continue,
                else => {},
            }
            ctx.warn("cannot remove '{s}': {s}", .{ operand, applet.errText(if (e == error.BadPathName) error.FileNotFound else e) });
            r.status = 1;
            continue;
        };
        const base = std.fs.path.basename(path);
        if (std.mem.eql(u8, base, ".") or std.mem.eql(u8, base, "..")) {
            ctx.warn("refusing to remove '.' or '..' directory: skipping '{s}'", .{operand});
            r.status = 1;
            continue;
        }
        if (had_sep and st.kind != .directory) {
            if (force and st.kind != .sym_link) continue; // as for a missing file: the name cannot be a directory
            ctx.warn("cannot remove '{s}': Not a directory", .{operand});
            r.status = 1;
            continue;
        }
        if (st.kind == .directory) {
            if (recursive) {
                r.removeTree(path);
            } else if (dir_ok) {
                r.removeEmptyDir(path);
            } else {
                ctx.warn("cannot remove '{s}': Is a directory", .{operand});
                r.status = 1;
            }
        } else {
            r.removeFile(path);
        }
    }
    return r.status;
}

test "rm's cases" {
    try @import("casetest.zig").run(@embedFile("testdata/rm.cases"), &run);
}

const testing = std.testing;
const fstest = @import("fstest.zig");

test "read-only files go, a directory without write permission keeps its entries (an error)" {
    if (builtin.os.tag == .windows) return error.SkipZigTest;
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const d = tmp.dir;
    try d.writeFile(testing.io, .{ .sub_path = "ro", .data = "R" });
    try @import("fsmode.zig").setPermsAt(testing.io, d, "ro", 0o400);
    var r = try fstest.run(arena, d, &run, "rm", &.{"ro"}, "");
    try testing.expectEqual(@as(u8, 0), r.status);
    try testing.expectError(error.FileNotFound, d.statFile(testing.io, "ro", .{}));
    try d.createDirPath(testing.io, "t/u");
    try d.writeFile(testing.io, .{ .sub_path = "t/u/f", .data = "F" });
    try @import("fsmode.zig").setPermsAt(testing.io, d, "t/u", 0o555);
    defer @import("fsmode.zig").setPermsAt(testing.io, d, "t/u", 0o755) catch {};
    r = try fstest.run(arena, d, &run, "rm", &.{ "-r", "t" }, "");
    // running as root nothing stops the removal; otherwise it is refused
    if (r.status == 1) {
        _ = try d.statFile(testing.io, "t/u/f", .{});
        try testing.expect(r.err.len > 0);
    }
}

test "-r on a link removes the link, never what it points to; the root is refused" {
    if (builtin.os.tag == .windows) return error.SkipZigTest;
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const d = tmp.dir;
    try d.createDirPath(testing.io, "keep");
    try d.writeFile(testing.io, .{ .sub_path = "keep/f", .data = "precious" });
    try d.symLink(testing.io, "keep", "l", .{});
    var r = try fstest.run(arena, d, &run, "rm", &.{ "-rf", "l" }, "");
    try testing.expectEqual(@as(u8, 0), r.status);
    try testing.expectError(error.FileNotFound, d.statFile(testing.io, "l", .{ .follow_symlinks = false }));
    try testing.expectEqualStrings("precious", try d.readFileAlloc(testing.io, "keep/f", arena, .unlimited));
    // a link with a slash is refused whole
    try d.symLink(testing.io, "keep", "l2", .{});
    r = try fstest.run(arena, d, &run, "rm", &.{ "-rf", "l2/" }, "");
    try testing.expectEqual(@as(u8, 1), r.status);
    try testing.expectEqualStrings("precious", try d.readFileAlloc(testing.io, "keep/f", arena, .unlimited));
    // the root, however it is written
    for ([_][]const u8{ "/", "//", "///" }) |root| {
        r = try fstest.run(arena, d, &run, "rm", &.{ "-rf", root }, "");
        try testing.expectEqual(@as(u8, 1), r.status);
    }
}
