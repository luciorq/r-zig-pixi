//! which: where a command is. `which [-as] NAME...`: for each NAME the
//! first executable file found along ctx.env's PATH (-a: every one), one
//! path per line, as `DIR/NAME` with DIR as PATH spells it. A NAME with a
//! slash is not searched for: it is tested as it is. -s prints nothing
//! (the status says). Status 0 when every NAME was found, 1 when one was
//! not, 2 for no NAME or an unknown option. Relative PATH entries are
//! relative to ctx.cwd; an empty entry is `.`; no PATH finds nothing.
//! Executable means a regular file (a link to one counts) the user may
//! execute. On Windows PATH is split at `;`, `\` also separates, and a
//! file is tried as NAME and, when NAME has no extension listed in
//! PATHEXT (.COM;.EXE;.BAT;.CMD when unset), as NAME with each extension;
//! an executable there is any file that exists with one of them. A path
//! is printed there with `/` and an added extension in lower case
//! (`C:/Windows/System32/cmd.exe`), as busybox for Windows prints it: a
//! configure script puts the answer into a Makefile, where a shell reads
//! it again and `\` would quote.
const std = @import("std");
const builtin = @import("builtin");
const applet = @import("applet.zig");
const opts = @import("opts.zig");

const win = builtin.os.tag == .windows;

fn isSep(c: u8) bool {
    return c == '/' or (win and c == '\\');
}

fn isExecutable(ctx: *applet.Ctx, path: []const u8) bool {
    const st = ctx.cwd.statFile(ctx.io, path, .{}) catch return false;
    if (st.kind != .file) return false;
    if (win) return true;
    @import("fsmode.zig").access(ctx.io, ctx.cwd, path, .{ .execute = true }) catch return false;
    return true;
}

fn hasListedExtension(name: []const u8, exts: []const u8) bool {
    const ext = std.fs.path.extension(name);
    if (ext.len == 0) return false;
    var it = std.mem.tokenizeScalar(u8, exts, ';');
    while (it.next()) |e| if (std.ascii.eqlIgnoreCase(e, ext)) return true;
    return false;
}

/// Appends to `found` each path that names an executable `dir`/`name`
/// (all of them with `all`, else the first).
fn search(ctx: *applet.Ctx, found: *std.ArrayList([]const u8), dir: ?[]const u8, name: []const u8, all: bool) !void {
    const base0 = if (dir) |d| blk: {
        if (d.len > 0 and win and isSep(d[d.len - 1])) break :blk try std.mem.concat(ctx.arena, u8, &.{ d, name });
        break :blk try std.mem.concat(ctx.arena, u8, &.{ d, "/", name });
    } else name;
    const base = if (win) blk: {
        const text = try ctx.arena.dupe(u8, base0);
        std.mem.replaceScalar(u8, text, '\\', '/');
        break :blk text;
    } else base0;
    if (!win) {
        if (isExecutable(ctx, base)) try found.append(ctx.arena, base);
        return;
    }
    const exts = ctx.env.get("PATHEXT") orelse ".COM;.EXE;.BAT;.CMD";
    if (hasListedExtension(name, exts) and isExecutable(ctx, base)) {
        try found.append(ctx.arena, base);
        if (!all) return;
    }
    var it = std.mem.tokenizeScalar(u8, exts, ';');
    while (it.next()) |e| {
        const cand = try std.mem.concat(ctx.arena, u8, &.{ base, try std.ascii.allocLowerString(ctx.arena, e) });
        if (isExecutable(ctx, cand)) {
            try found.append(ctx.arena, cand);
            if (!all) return;
        }
    }
}

pub fn run(ctx: *applet.Ctx, args: []const []const u8) anyerror!u8 {
    var p: opts.Parser = .{ .args = args, .shorts = "as" };
    var all = false;
    var silent = false;
    while (p.next(ctx.arena) catch |e| return p.report(ctx, e)) |o| {
        if (o.short == 'a') all = true else silent = true;
    }
    const names = p.rest();
    if (names.len == 0) return ctx.usage("missing operand", .{});
    var status: u8 = 0;
    for (names) |name| {
        var found: std.ArrayList([]const u8) = .empty;
        if (name.len > 0) {
            if (std.mem.indexOfAny(u8, name, if (win) "/\\" else "/") != null) {
                try search(ctx, &found, null, name, all);
                // Windows: `/usr/bin/find` as a command is the applet (applet.binName): it is there
                if (win and found.items.len == 0 and ctx.find(name) != null) try found.append(ctx.arena, name);
            } else if (ctx.env.get("PATH")) |path| {
                if (path.len > 0) {
                    var it = std.mem.splitScalar(u8, path, if (win) ';' else ':');
                    while (it.next()) |entry| {
                        // a Windows PATH entry may be quoted ("C:\Program Files\x")
                        const dir = if (win) std.mem.trim(u8, entry, "\"") else entry;
                        try search(ctx, &found, if (dir.len == 0) "." else dir, name, all);
                        if (found.items.len > 0 and !all) break;
                    }
                }
            }
        }
        if (found.items.len == 0) {
            status = 1;
            continue;
        }
        if (!silent) for (found.items) |f| {
            try ctx.out.writeAll(f);
            try ctx.out.writeByte('\n');
        };
    }
    return status;
}

const misctest = @import("misctest.zig");

test "no PATH finds nothing; an empty entry is the current directory" {
    if (win) return error.SkipZigTest;
    const t = std.testing;
    var f: misctest.Fixture = undefined;
    f.init("");
    defer f.deinit();
    const io = f.ctx.io;
    try f.write("prog", "x");
    const fh = try f.tmp.dir.openFile(io, "prog", .{});
    defer fh.close(io);
    try fh.setPermissions(io, @import("fsmode.zig").perms(0o755));
    try t.expectEqual(@as(u8, 1), try f.run(&run, &.{"prog"}));
    try f.env.put("PATH", "nowhere::other");
    try t.expectEqual(@as(u8, 0), try f.run(&run, &.{"prog"}));
    try t.expectEqualStrings("./prog\n", f.stdout());
}

test "absolute paths are tested as they are" {
    if (win) return error.SkipZigTest;
    const t = std.testing;
    var f: misctest.Fixture = undefined;
    f.init("");
    defer f.deinit();
    try t.expectEqual(@as(u8, 0), try f.run(&run, &.{"/bin/sh"}));
    try t.expectEqualStrings("/bin/sh\n", f.stdout());
    f.out.clearRetainingCapacity();
    try t.expectEqual(@as(u8, 1), try f.run(&run, &.{"/dev/null"}));
    try t.expectEqualStrings("", f.stdout());
}

test "Windows: PATHEXT and a name with an extension" {
    if (!win) return error.SkipZigTest;
    const t = std.testing;
    var f: misctest.Fixture = undefined;
    f.init("");
    defer f.deinit();
    try f.tmp.dir.createDirPath(f.ctx.io, "bin");
    try f.write("bin\\tool.exe", "x");
    try f.write("bin\\script.cmd", "x");
    try f.env.put("PATH", "bin");
    try t.expectEqual(@as(u8, 0), try f.run(&run, &.{ "tool", "script.cmd" }));
    try t.expectEqualStrings("bin/tool.exe\nbin/script.cmd\n", f.stdout());
}

test "Windows: PATH split at ';', -a, -s, a missing name, an empty entry" {
    if (!win) return error.SkipZigTest;
    const t = std.testing;
    var f: misctest.Fixture = undefined;
    f.init("");
    defer f.deinit();
    const io = f.ctx.io;
    try f.tmp.dir.createDirPath(io, "bin");
    try f.tmp.dir.createDirPath(io, "bin2");
    try f.write("bin\\prog.exe", "x");
    try f.write("bin2\\prog.bat", "y");
    try f.write("bin\\tool.cmd", "t");
    try f.write("plain", "not a program: no extension");
    try f.env.put("PATH", "bin;bin2");
    try t.expectEqual(@as(u8, 0), try f.run(&run, &.{ "-a", "prog", "tool" }));
    try t.expectEqualStrings("bin/prog.exe\nbin2/prog.bat\nbin/tool.cmd\n", f.stdout());
    f.out.clearRetainingCapacity();
    try t.expectEqual(@as(u8, 1), try f.run(&run, &.{ "prog", "nope", "plain" }));
    try t.expectEqualStrings("bin/prog.exe\n", f.stdout());
    f.out.clearRetainingCapacity();
    try t.expectEqual(@as(u8, 0), try f.run(&run, &.{ "-s", "tool" }));
    try t.expectEqualStrings("", f.stdout());
    try f.env.put("PATH", ";bin");
    try t.expectEqual(@as(u8, 0), try f.run(&run, &.{"tool"}));
    try t.expectEqualStrings("bin/tool.cmd\n", f.stdout());
    // a PATH entry and a name written with backslashes: printed with /
    f.out.clearRetainingCapacity();
    try f.env.put("PATH", ".\\bin2;.\\bin\\");
    try t.expectEqual(@as(u8, 0), try f.run(&run, &.{ "tool", "bin\\prog", "PROG" }));
    try t.expectEqualStrings("./bin/tool.cmd\nbin/prog.exe\n./bin2/PROG.bat\n", f.stdout());
}

test "which's cases" {
    try @import("casetest.zig").run(@embedFile("testdata/which.cases"), &run);
}
