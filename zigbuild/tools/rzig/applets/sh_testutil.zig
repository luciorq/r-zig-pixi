//! A helper for the shell's Zig tests: run a script with `sh -c` on buffers
//! in an empty directory and look at its output and status. (The case files
//! in testdata/ are the bulk of the tests; these are for the pieces whose
//! files they belong to.)
const std = @import("std");
const Io = std.Io;
const applet = @import("applet.zig");
const sh = @import("sh.zig");
const testtab = @import("sh_testtab.zig");

pub const Result = struct { out: []const u8, err: []const u8, status: u8 };

pub fn run(arena: std.mem.Allocator, script: []const u8, stdin: []const u8) !Result {
    const io = std.testing.io;
    var env: std.process.Environ.Map = .init(arena);
    const in = try arena.create(Io.Reader);
    in.* = .fixed(stdin);
    const out = try arena.create(Io.Writer.Allocating);
    out.* = .init(arena);
    const err = try arena.create(Io.Writer.Allocating);
    err.* = .init(arena);
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var ctx: applet.Ctx = .{
        .io = io,
        .arena = arena,
        .env = &env,
        .name = "sh",
        .in = in,
        .out = &out.writer,
        .err = &err.writer,
        .cwd = tmp.dir,
        .table = &testtab.table,
    };
    const st = try sh.run(&ctx, &.{ "-c", script });
    return .{ .out = out.written(), .err = err.written(), .status = st };
}

/// The script's standard output must be `want`, and its status 0.
pub fn expectOut(script: []const u8, want: []const u8) !void {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const r = try run(arena_state.allocator(), script, "");
    try std.testing.expectEqualStrings(want, r.out);
    try std.testing.expectEqual(@as(u8, 0), r.status);
}

/// Standard output `want` and exit status `status`.
pub fn expectStatus(script: []const u8, want: []const u8, status: u8) !void {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const r = try run(arena_state.allocator(), script, "");
    try std.testing.expectEqualStrings(want, r.out);
    try std.testing.expectEqual(status, r.status);
}
