//! conda-provenance: the publish guard of register M-17 (M17-2):
//!
//!   conda-provenance PKG.conda...
//!
//! A package whose info/licenses holds zig's licence texts
//! (licenses/zig/, recipe/build.sh copies them into every package with
//! zig-built files) must also hold licenses/zig/PROVENANCE.txt with the
//! line `zig-from: upstream ...`: R in it was built with upstream zig,
//! the sha256-pinned ziglang.org release (scripts/conda-package.sh). A
//! package without zig's licences (the metapackages) passes. Prints one
//! line per package; exit 0; 1 when a package fails; 2 for a read error.
//! build.yaml's conda-publish job runs it (zigbuild/conda/build.zig's
//! `guard` step) before any upload. std only.
const std = @import("std");
const Io = std.Io;
const mem = std.mem;
const conda = @import("check_macho_relocatable.zig");

const dir = "info/licenses/licenses/zig/";
const provenance = dir ++ "PROVENANCE.txt";

pub const Verdict = enum { no_zig, upstream, missing, not_upstream };

/// What one package's info files say: `zig` is whether licenses/zig/
/// has any file, `text` PROVENANCE.txt's (null when absent).
pub fn verdict(zig: bool, text: ?[]const u8) Verdict {
    if (!zig) return .no_zig;
    const t = text orelse return .missing;
    var lines = mem.splitScalar(u8, t, '\n');
    while (lines.next()) |line| {
        if (mem.startsWith(u8, mem.trimEnd(u8, line, "\r"), "zig-from: upstream")) return .upstream;
    }
    return .not_upstream;
}

const Scan = struct {
    gpa: mem.Allocator,
    zig: *bool,
    text: *?[]const u8,
};

fn visit(s: Scan, name: []const u8, data: []const u8) !void {
    if (mem.startsWith(u8, name, dir)) s.zig.* = true;
    if (mem.eql(u8, name, provenance)) s.text.* = try s.gpa.dupe(u8, data);
}

fn check(gpa: mem.Allocator, io: Io, path: []const u8) !Verdict {
    const zip = try Io.Dir.cwd().readFileAlloc(io, path, gpa, .limited(8 << 30));
    const info = try conda.members(gpa, zip, "info-");
    if (info.items.len == 0) return error.BadConda;
    var zig = false;
    var text: ?[]const u8 = null;
    for (info.items) |m| try conda.eachFile(gpa, m, Scan{ .gpa = gpa, .zig = &zig, .text = &text }, visit);
    return verdict(zig, text);
}

pub fn main(init: std.process.Init) !u8 {
    const arena = init.arena.allocator();
    const io = init.io;
    const args = try init.minimal.args.toSlice(arena);
    if (args.len < 2) {
        std.debug.print("usage: conda-provenance PKG.conda...\n", .{});
        return 2;
    }
    var rc: u8 = 0;
    for (args[1..]) |path| {
        const name = std.fs.path.basename(path);
        const v = check(arena, io, path) catch |err| {
            std.debug.print("conda-provenance: {s}: cannot read ({t})\n", .{ path, err });
            return 2;
        };
        switch (v) {
            .no_zig => std.debug.print("conda-provenance: {s}: no zig-built files (no zig licences)\n", .{name}),
            .upstream => std.debug.print("conda-provenance: {s}: upstream zig\n", .{name}),
            .missing, .not_upstream => {
                rc = 1;
                std.debug.print("conda-provenance: {s}: {s}: not published\n", .{ name, if (v == .missing) "zig's licences but no " ++ provenance else provenance ++ " does not name upstream zig" });
            },
        }
    }
    return rc;
}

test verdict {
    try std.testing.expectEqual(.no_zig, verdict(false, null));
    try std.testing.expectEqual(.missing, verdict(true, null));
    try std.testing.expectEqual(.upstream, verdict(true, "zig-version: 0.17.1\nzig-from: upstream (ziglang.org release, PyPI ziglang wheel)\n"));
    try std.testing.expectEqual(.not_upstream, verdict(true, "zig-version: 0.17.1\nzig-from: conda-forge zig-0.17.1-h1\n"));
    try std.testing.expectEqual(.not_upstream, verdict(true, "zig-from: ZIG_BIN, with no fetch-zig.sh marker beside it\n"));
}
