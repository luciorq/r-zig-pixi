//! A fixture for the misc group's Zig tests: a context on buffers and a
//! temporary directory, for what case files cannot say (times, bytes
//! that a command line cannot hold, output that depends on the machine).
//!
//!     var f: misctest.Fixture = undefined;
//!     f.init("stdin text");
//!     defer f.deinit();
//!     try std.testing.expectEqual(@as(u8, 0), try f.run(&run, &.{"arg"}));
//!     try std.testing.expectEqualStrings("out\n", f.stdout());
const std = @import("std");
const Io = std.Io;
const applet = @import("applet.zig");

pub const Fixture = struct {
    arena_state: std.heap.ArenaAllocator,
    env: std.process.Environ.Map,
    in: Io.Reader,
    out: Io.Writer.Allocating,
    err: Io.Writer.Allocating,
    tmp: std.testing.TmpDir,
    ctx: applet.Ctx,

    /// Sets the fixture up in place (the context points into it).
    pub fn init(f: *Fixture, stdin: []const u8) void {
        f.arena_state = .init(std.testing.allocator);
        const arena = f.arena_state.allocator();
        f.env = .init(arena);
        f.in = .fixed(stdin);
        f.out = .init(arena);
        f.err = .init(arena);
        f.tmp = std.testing.tmpDir(.{ .iterate = true });
        f.ctx = .{
            .io = std.testing.io,
            .arena = arena,
            .env = &f.env,
            .name = "test",
            .in = &f.in,
            .out = &f.out.writer,
            .err = &f.err.writer,
            .cwd = f.tmp.dir,
        };
    }

    pub fn deinit(f: *Fixture) void {
        f.tmp.cleanup();
        f.arena_state.deinit();
    }

    /// The applet's status; its output stays in `stdout()` and `stderr()`.
    pub fn run(f: *Fixture, run_fn: applet.Run, args: []const []const u8) !u8 {
        return run_fn(&f.ctx, args);
    }

    pub fn stdout(f: *Fixture) []const u8 {
        return f.out.written();
    }

    pub fn stderr(f: *Fixture) []const u8 {
        return f.err.written();
    }

    /// A file in the directory.
    pub fn write(f: *Fixture, path: []const u8, data: []const u8) !void {
        try f.tmp.dir.writeFile(f.ctx.io, .{ .sub_path = path, .data = data });
    }
};
