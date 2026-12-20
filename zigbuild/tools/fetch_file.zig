//! fetch_file: one url into one file, with download.zig (its tries, its
//! child per try, its proxy rules), for scripts/fetch-zig.sh, so the envs
//! need no curl (decision 2a of 2026-12-19: conda-forge's curl brought
//! conda-forge's libcurl, OpenSSL, krb5 and libssh2 into every env, and a
//! package's configure could link them).
//!
//!   zig run zigbuild/tools/fetch_file.zig -- <url> <dest>
//!
//! Exit 0 when <dest> is the whole file, 1 when no try got it (the
//! reasons on stderr), 2 on a wrong call. The caller checks the sha256.
const std = @import("std");
const download = @import("download.zig");

const usage = "usage: fetch_file <url> <dest>\n";

pub fn main(init: std.process.Init) !u8 {
    const arena = init.arena.allocator();
    const io = init.io;
    const args = try init.minimal.args.toSlice(arena);
    // one download try, in a child of download.download
    if (download.child(arena, io, init.environ_map, args)) |rc| return rc;
    if (args.len != 3) {
        std.debug.print("{s}", .{usage});
        return 2;
    }
    const sources = [_]download.Source{.{ .url = args[1] }};
    const ok = try download.download(arena, io, init.environ_map, args[2], &sources, .{ .command = "pixi run fetch-zig" });
    return if (ok) 0 else 1;
}
