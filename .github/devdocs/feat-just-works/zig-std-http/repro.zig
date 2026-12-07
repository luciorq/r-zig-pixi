//! Minimal client for the two std.http faults: one GET with std.http.Client, proxies from
//! the environment (as `zig fetch` and `zig build` do), and an Authorization header.
//! zig build-exe repro.zig && https_proxy=http://127.0.0.1:PORT ./repro https://host/path
const std = @import("std");

pub fn main(init: std.process.Init) !u8 {
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);
    if (args.len < 2) return 2;
    var client: std.http.Client = .{ .allocator = arena, .io = init.io };
    defer client.deinit();
    try client.initDefaultProxies(arena, init.environ_map);
    var body: std.Io.Writer.Allocating = .init(arena);
    const res = client.fetch(.{
        .location = .{ .url = args[1] },
        .response_writer = &body.writer,
        .headers = .{ .authorization = .{ .override = "Bearer SECRET-TOKEN" } },
    }) catch |err| {
        std.debug.print("error: {t}\n", .{err});
        return 1;
    };
    std.debug.print("status {d}, {d} body bytes\n", .{ @backingInt(res.status), body.written().len });
    return 0;
}
