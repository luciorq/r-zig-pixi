//! adhoc-sign: rzig's macOS ad-hoc signature, a build-machine tool of
//! rzig's build.zig (backlog N15-6): <in> copied to <out>, made
//! user-writable, then signed by `/usr/bin/codesign --force --sign -`.
//! It replaces a `/bin/sh -c 'cp; chmod u+w; codesign'` step: no shell,
//! cp or chmod from PATH. codesign stays: zig writes only a linker
//! signature (adhoc,linker-signed), and only on arm64, and macho_exports.zig
//! only re-hashes a signature that is there (build.zig says why rzig needs
//! codesign's). Exit 0 when signed, 1 when the copy or codesign failed,
//! 2 on a usage error.
const std = @import("std");
const Io = std.Io;

const usage = "usage: adhoc-sign <in> <out>\n";

/// codesign by its path: always there on macOS, as xcrun is.
pub const codesign = "/usr/bin/codesign";

pub fn main(init: std.process.Init) !u8 {
    const arena = init.arena.allocator();
    const io = init.io;
    const args = try init.minimal.args.toSlice(arena);
    if (args.len != 3) {
        std.debug.print("{s}", .{usage});
        return 2;
    }
    copyWritable(io, args[1], args[2]) catch |err| {
        std.debug.print("adhoc-sign: cannot copy {s} to {s}: {t}\n", .{ args[1], args[2], err });
        return 1;
    };
    const argv = signArgv(args[2]);
    var child = std.process.spawn(io, .{ .argv = &argv }) catch |err| {
        std.debug.print("adhoc-sign: cannot run {s}: {t}\n", .{ codesign, err });
        return 1;
    };
    const term = try child.wait(io);
    if (!term.success()) {
        std.debug.print("adhoc-sign: {s} failed on {s}\n", .{ codesign, args[2] });
        return 1;
    }
    return 0;
}

/// codesign's command line: an ad-hoc signature (`-`) that replaces
/// zig's linker signature (`--force`).
pub fn signArgv(file: []const u8) [5][]const u8 {
    return .{ codesign, "--force", "--sign", "-", file };
}

/// `src` copied to `dst` with its mode plus u+w (`cp`, then `chmod u+w`):
/// codesign rewrites the file in place.
pub fn copyWritable(io: Io, src: []const u8, dst: []const u8) !void {
    const cwd = Io.Dir.cwd();
    const st = try cwd.statFile(io, src, .{});
    try cwd.copyFile(src, cwd, dst, io, .{ .permissions = .fromMode(st.permissions.toMode() | 0o200) });
}

test "a read-only file copied with its mode and u+w; codesign's command line" {
    const testing = std.testing;
    if (@import("builtin").os.tag == .windows) return error.SkipZigTest; // no unix mode
    const io = testing.io;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(io, .{ .sub_path = "in", .data = "\xcf\xfa\xed\xfe" });
    try tmp.dir.setFilePermissions(io, "in", .fromMode(0o555), .{});
    const base = try tmp.dir.realPathFileAlloc(io, ".", testing.allocator);
    defer testing.allocator.free(base);
    const in = try std.fmt.allocPrint(testing.allocator, "{s}/in", .{base});
    defer testing.allocator.free(in);
    const out = try std.fmt.allocPrint(testing.allocator, "{s}/out", .{base});
    defer testing.allocator.free(out);
    try copyWritable(io, in, out);
    const st = try tmp.dir.statFile(io, "out", .{});
    try testing.expectEqual(@as(std.posix.mode_t, 0o755), st.permissions.toMode() & 0o777);
    var buf: [8]u8 = undefined;
    try testing.expectEqualStrings("\xcf\xfa\xed\xfe", try tmp.dir.readFile(io, "out", &buf));
    const argv = signArgv("x/rzig");
    const line = try std.mem.join(testing.allocator, " ", &argv);
    defer testing.allocator.free(line);
    try testing.expectEqualStrings("/usr/bin/codesign --force --sign - x/rzig", line);
}
