//! The targets the three repositories build for: one record per conda
//! subdir, with the facts every repository needs and no project's own.
//! A repository keeps its own fields beside these (r-zig-pixi: R's config
//! set, R_ARCH, the glibc and macOS floors in its zig query; libs-zig-pixi:
//! the wrapper's GNU prefix, dlltool's -m, the rc target) and reads these
//! from here, so the names the repositories share (the zig-libs directory
//! above all, libs-zig-pixi's CONTRACT.md) are one value.
//!
//! No import but std, and nothing of `rewrite`'s: build scripts and tests
//! import this file without the wrapper (root.zig and build.zig re-export
//! it).
//!
//! emscripten-wasm64 is a record before any repository builds for it:
//! zig cc's wasm64-emscripten objects linked by `emcc -m64` work for C,
//! C++, setjmp and side modules (r-zig-pixi wave 19 S11-F20); a wasm64
//! Fortran runtime does not exist yet.
const std = @import("std");

pub const Os = enum { linux, macos, windows, emscripten };
pub const Cpu = enum { x86_64, aarch64, wasm32, wasm64 };

pub const Target = struct {
    /// conda's subdir: the key
    subdir: []const u8,
    os: Os,
    cpu: Cpu,
    /// zig's target triple, no OS version floor (a repository adds its
    /// own floor to its query)
    zig_triple: []const u8,
    /// the directory of the target's zig-built static libraries:
    /// <env>/zig-libs/<zig_libs> (libs-zig-pixi's CONTRACT.md)
    zig_libs: []const u8,
    /// flang's target triple: flang-pixi's <triple>-flang and its runtime
    /// directory
    flang: []const u8,
};

/// The Emscripten version the emscripten rows of the shared test table
/// passed with (emscripten-forge 6x's emscripten 6.0.8), as zig's version
/// is build.zig.zon's minimum_zig_version. The conda pin that pixi and
/// rattler-build solve stays in each repository's manifest or
/// variants.yaml, and a test there checks it against this value.
pub const emscripten_version = "6.0.8";

pub const all = [_]Target{
    .{ .subdir = "linux-64", .os = .linux, .cpu = .x86_64, .zig_triple = "x86_64-linux-gnu", .zig_libs = "x86_64-linux-gnu", .flang = "x86_64-conda-linux-gnu" },
    .{ .subdir = "linux-aarch64", .os = .linux, .cpu = .aarch64, .zig_triple = "aarch64-linux-gnu", .zig_libs = "aarch64-linux-gnu", .flang = "aarch64-conda-linux-gnu" },
    .{ .subdir = "osx-64", .os = .macos, .cpu = .x86_64, .zig_triple = "x86_64-macos-none", .zig_libs = "x86_64-macos", .flang = "x86_64-apple-darwin13.4.0" },
    .{ .subdir = "osx-arm64", .os = .macos, .cpu = .aarch64, .zig_triple = "aarch64-macos-none", .zig_libs = "aarch64-macos", .flang = "arm64-apple-darwin20.0.0" },
    .{ .subdir = "win-64", .os = .windows, .cpu = .x86_64, .zig_triple = "x86_64-windows-gnu", .zig_libs = "x86_64-windows-gnu", .flang = "x86_64-w64-windows-gnu" },
    .{ .subdir = "win-arm64", .os = .windows, .cpu = .aarch64, .zig_triple = "aarch64-windows-gnu", .zig_libs = "aarch64-windows-gnu", .flang = "aarch64-w64-windows-gnu" },
    .{ .subdir = "emscripten-wasm32", .os = .emscripten, .cpu = .wasm32, .zig_triple = "wasm32-emscripten", .zig_libs = "wasm32-emscripten", .flang = "wasm32-unknown-emscripten" },
    .{ .subdir = "emscripten-wasm64", .os = .emscripten, .cpu = .wasm64, .zig_triple = "wasm64-emscripten", .zig_libs = "wasm64-emscripten", .flang = "wasm64-unknown-emscripten" },
};

/// The record of `subdir`, or null.
pub fn find(subdir: []const u8) ?*const Target {
    for (&all) |*t| if (std.mem.eql(u8, t.subdir, subdir)) return t;
    return null;
}

/// The record of `os` on `cpu`, or null.
pub fn findOs(os: Os, cpu: Cpu) ?*const Target {
    for (&all) |*t| if (t.os == os and t.cpu == cpu) return t;
    return null;
}

const testing = std.testing;

test "one record per subdir, and per OS and CPU" {
    for (all, 0..) |t, i| {
        for (all[i + 1 ..]) |u| {
            try testing.expect(!std.mem.eql(u8, t.subdir, u.subdir));
            try testing.expect(t.os != u.os or t.cpu != u.cpu);
        }
        try testing.expectEqual(&all[i], find(t.subdir).?);
        try testing.expectEqual(&all[i], findOs(t.os, t.cpu).?);
        // zig parses each triple, and to the record's OS and CPU
        const q = try std.Target.Query.parse(.{ .arch_os_abi = t.zig_triple });
        try testing.expectEqualStrings(@tagName(t.cpu), @tagName(q.cpu_arch.?));
        try testing.expectEqualStrings(@tagName(t.os), @tagName(q.os_tag.?));
    }
    try testing.expect(find("linux-32") == null);
    try testing.expectEqualStrings("wasm32-emscripten", find("emscripten-wasm32").?.zig_libs);
}
