//! mkdir: make directories (POSIX.1-2024 mkdir).
//!
//! Options: -p (make the parents too, and an existing directory is not an
//! error), -m MODE (octal or symbolic, see fsmode.zig; symbolic modes
//! start from a=rwx, as POSIX says, and the set-user-ID, set-group-ID and
//! sticky bits can be given), -v (prints `mkdir: created directory 'x'`
//! on stdout for each one made); long forms --parents --mode=MODE
//! --verbose. Without -m a new directory gets 0777 less the umask. With
//! -p the parents get 0777 less the umask and at least u+wx. A bad mode
//! is status 1; no operand is status 2. On Windows -m is read and
//! checked and then has no effect (a directory has no mode there).
const std = @import("std");
const applet = @import("applet.zig");
const opts = @import("opts.zig");
const fsmode = @import("fsmode.zig");

const longs = [_]opts.Long{
    .{ .name = "parents", .short = 'p' },
    .{ .name = "mode", .arg = true, .short = 'm' },
    .{ .name = "verbose", .short = 'v' },
};

const Maker = struct {
    ctx: *applet.Ctx,
    verbose: bool,
    /// the mode text's meaning for the last component, when -m was given
    final_mode: ?u32,
    umask: u32,

    fn said(m: *Maker, path: []const u8) void {
        if (m.verbose) m.ctx.out.print("{s}: created directory '{s}'\n", .{ m.ctx.name, path }) catch {};
    }

    /// One directory, whose parent exists.
    fn one(m: *Maker, path: []const u8, last: bool) !void {
        const ctx = m.ctx;
        if (path.len == 0) return error.FileNotFound; // Windows' calls take "" as the current directory
        const wanted = last and m.final_mode != null;
        try ctx.cwd.createDir(ctx.io, path, fsmode.perms(if (wanted) 0o700 else 0o777));
        if (wanted) {
            try fsmode.setMode(ctx, path, m.final_mode.?);
        } else if (!last and m.umask & 0o300 != 0) {
            try fsmode.setMode(ctx, path, (0o777 & ~m.umask) | 0o300);
        }
        m.said(path);
    }

    fn isDir(m: *Maker, path: []const u8) bool {
        const st = m.ctx.cwd.statFile(m.ctx.io, path, .{}) catch return false;
        return st.kind == .directory;
    }

    /// `path` and the parents it lacks (mkdir -p); an existing directory is fine.
    fn parents(m: *Maker, path: []const u8, last: bool) !void {
        if (path.len == 0) return error.FileNotFound;
        if (m.isDir(path)) return;
        m.one(path, last) catch |e| switch (e) {
            error.FileNotFound => {
                const trimmed = std.mem.trimEnd(u8, path, "/\\");
                const parent = std.fs.path.dirname(trimmed) orelse return e;
                if (parent.len == 0) return e;
                try m.parents(parent, false);
                // `a/.` or `a/..` is there once `a` is
                m.one(path, last) catch |e2| {
                    if (e2 == error.PathAlreadyExists and m.isDir(path)) return;
                    return e2;
                };
            },
            // made by someone else meanwhile, or a link to one: a directory is fine
            error.PathAlreadyExists => if (!m.isDir(path)) return e,
            else => return e,
        };
    }
};

pub fn run(ctx: *applet.Ctx, args: []const []const u8) anyerror!u8 {
    var p: opts.Parser = .{ .args = args, .shorts = "pm:v", .longs = &longs, .permute = true };
    var parents = false;
    var verbose = false;
    var mode_text: ?[]const u8 = null;
    while (p.next(ctx.arena) catch |e| return p.report(ctx, e)) |o| switch (o.short) {
        'p' => parents = true,
        'm' => mode_text = o.arg.?,
        'v' => verbose = true,
        else => unreachable,
    };
    const operands = p.rest();
    if (operands.len == 0) return ctx.usage("missing operand", .{});
    const um = fsmode.umask();
    var final: ?u32 = null;
    if (mode_text) |t| {
        const spec = fsmode.parse(ctx.arena, t) catch |e| switch (e) {
            error.InvalidMode => {
                ctx.warn("invalid mode '{s}'", .{t});
                return 1;
            },
            else => |other| return other,
        };
        final = fsmode.apply(spec, 0o777, true, um);
    }
    var m: Maker = .{ .ctx = ctx, .verbose = verbose, .final_mode = final, .umask = um };
    var status: u8 = 0;
    for (operands) |path| {
        const res = if (parents) m.parents(path, true) else m.one(path, true);
        res catch |e| {
            ctx.warn("cannot create directory '{s}': {s}", .{ path, applet.errText(if (e == error.BadPathName) error.FileNotFound else e) });
            status = 1;
        };
    }
    return status;
}

test "mkdir's cases" {
    try @import("casetest.zig").run(@embedFile("testdata/mkdir.cases"), &run);
}

const testing = std.testing;
const fstest = @import("fstest.zig");
const builtin = @import("builtin");

test "modes of the directories made" {
    if (builtin.os.tag == .windows) return error.SkipZigTest;
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    // directories made with mode 0 or 0555 would stay behind otherwise
    defer for (0..12) |i| {
        var buf: [8]u8 = undefined;
        tmp.dir.setFilePermissions(testing.io, std.fmt.bufPrint(&buf, "d{d}", .{i}) catch unreachable, fsmode.perms(0o755), .{}) catch {};
    };
    const um = fsmode.umask();
    var r = try fstest.run(arena, tmp.dir, &run, "mkdir", &.{"plain"}, "");
    try testing.expectEqual(@as(u8, 0), r.status);
    try testing.expectEqual(@as(u32, 0o777 & ~um), try fstest.modeAt(tmp.dir, "plain"));
    // the mode text and the mode it gives (symbolic ones start from a=rwx; GNU, busybox and POSIX agree)
    const cases = [_]struct { text: []const u8, want: u32 }{
        .{ .text = "700", .want = 0o700 },
        .{ .text = "0755", .want = 0o755 },
        .{ .text = "u=rwx,g=rx,o=", .want = 0o750 },
        .{ .text = "a+x", .want = 0o777 },
        .{ .text = "u+x", .want = 0o777 },
        .{ .text = "go-w", .want = 0o755 },
        .{ .text = "=rx", .want = 0o555 },
        .{ .text = "g=u", .want = 0o777 },
        .{ .text = "4755", .want = 0o4755 },
        .{ .text = "2755", .want = 0o2755 },
        .{ .text = "1777", .want = 0o1777 },
        .{ .text = "0", .want = 0 },
    };
    for (cases, 0..) |c, i| {
        const name = try std.fmt.allocPrint(arena, "d{d}", .{i});
        r = try fstest.run(arena, tmp.dir, &run, "mkdir", &.{ "-m", c.text, name }, "");
        try testing.expectEqual(@as(u8, 0), r.status);
        testing.expectEqual(c.want & ~(if (c.text[0] == '=') um else 0), try fstest.modeAt(tmp.dir, name)) catch |e| {
            std.debug.print("-m {s}\n", .{c.text});
            return e;
        };
    }
    r = try fstest.run(arena, tmp.dir, &run, "mkdir", &.{ "-m", "u=rwx", "um" }, "");
    try testing.expectEqual(@as(u32, 0o777), try fstest.modeAt(tmp.dir, "um"));
    // a bad mode makes nothing and is status 1
    r = try fstest.run(arena, tmp.dir, &run, "mkdir", &.{ "-m", "999", "bad" }, "");
    try testing.expectEqual(@as(u8, 1), r.status);
    try testing.expectError(error.FileNotFound, tmp.dir.statFile(testing.io, "bad", .{}));
}

test "-p: parents get 0777 less the umask, the last one the -m mode" {
    if (builtin.os.tag == .windows) return error.SkipZigTest;
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const um = fsmode.umask();
    const r = try fstest.run(arena, tmp.dir, &run, "mkdir", &.{ "-pm", "711", "pm/a/b" }, "");
    try testing.expectEqual(@as(u8, 0), r.status);
    try testing.expectEqual(@as(u32, (0o777 & ~um) | 0o300), try fstest.modeAt(tmp.dir, "pm"));
    try testing.expectEqual(@as(u32, (0o777 & ~um) | 0o300), try fstest.modeAt(tmp.dir, "pm/a"));
    try testing.expectEqual(@as(u32, 0o711), try fstest.modeAt(tmp.dir, "pm/a/b"));
}
