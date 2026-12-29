//! Test support for the file applets' Zig tests: runs an applet on buffers
//! in a temporary directory, so a test can then look at what casetest's
//! case files cannot see (modes, times, links). Used from `test` blocks
//! only. std only.
const std = @import("std");
const Io = std.Io;
const applet = @import("applet.zig");

pub const Result = struct {
    status: u8,
    out: []const u8,
    err: []const u8,
};

/// `run_fn` called `name` with `args`, in `dir`, stdin `input`. All memory
/// is the arena's.
pub fn run(arena: std.mem.Allocator, dir: Io.Dir, run_fn: applet.Run, name: []const u8, args: []const []const u8, input: []const u8) !Result {
    const env = try arena.create(std.process.Environ.Map);
    env.* = .init(arena);
    try env.put("USER", "rzig-test-user");
    var in: Io.Reader = .fixed(input);
    const out = try arena.create(Io.Writer.Allocating);
    out.* = .init(arena);
    const err = try arena.create(Io.Writer.Allocating);
    err.* = .init(arena);
    var ctx: applet.Ctx = .{
        .io = std.testing.io,
        .arena = arena,
        .env = env,
        .name = name,
        .in = &in,
        .out = &out.writer,
        .err = &err.writer,
        .cwd = dir,
    };
    const status = run_fn(&ctx, args) catch |e| blk: {
        err.writer.print("{s}: error {t}\n", .{ name, e }) catch {};
        break :blk 125;
    };
    return .{ .status = status, .out = out.written(), .err = err.written() };
}

/// The unix mode bits (low 12) of `path` without following a final symlink.
pub fn modeAt(dir: Io.Dir, path: []const u8) !u32 {
    const st = try dir.statFile(std.testing.io, path, .{ .follow_symlinks = false });
    return @intCast(st.permissions.toMode() & 0o7777);
}
