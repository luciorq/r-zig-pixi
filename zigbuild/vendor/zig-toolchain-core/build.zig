//! zig-toolchain-core: the compiler-wrapper rules, link shims and checks
//! shared by libs-zig-pixi, r-zig-pixi and flang-pixi.
//!
//!   zig build          the link shims, under zig-out/lib/<target>/
//!   zig build test     unit tests, plus the shim test program for
//!                      x86_64-windows-gnu under zig-out/bin/ (run it on
//!                      Windows: it prints "lib_run=7" and "ok")
const std = @import("std");

pub fn build(b: *std.Build) void {
    const optimize = b.standardOptimizeOption(.{});
    const win64 = b.resolveTargetQuery(.{ .cpu_arch = .x86_64, .os_tag = .windows, .abi = .gnu });

    // the setjmp shim, as one object (register M-3); always ReleaseSmall
    // and stripped, so its bytes depend only on the source and the zig
    const shim = b.addObject(.{
        .name = "setjmp-shim",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/shim/setjmp.zig"),
            .target = win64,
            .optimize = .ReleaseSmall,
            .strip = true,
        }),
    });
    b.getInstallStep().dependOn(&b.addInstallFile(
        shim.getEmittedBin(),
        "lib/x86_64-windows-gnu/setjmp-shim.o",
    ).step);

    const test_step = b.step("test", "Run the unit tests and build the shim test program");

    // the shim test program: setjmp/longjmp across two C objects, linked
    // with the shim
    const prog = b.addExecutable(.{
        .name = "setjmp-shim-test",
        .root_module = b.createModule(.{
            .target = win64,
            .optimize = optimize,
            .link_libc = true,
            .strip = true,
        }),
    });
    prog.root_module.addCSourceFiles(.{ .files = &.{ "tests/shim/lib.c", "tests/shim/main.c" } });
    prog.root_module.addObject(shim);
    test_step.dependOn(&b.addInstallArtifact(prog, .{}).step);

    // unit tests of the Zig sources
    const unit = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/root.zig"),
            .target = b.graph.host,
            .optimize = .Debug,
        }),
    });
    test_step.dependOn(&b.addRunArtifact(unit).step);

    // the shared test table: every row of tests/table/*.zon against
    // rewrite (tests/table/README.md); -Dzig also runs the rows for one zig
    const zig = b.option(enum { upstream, conda_forge }, "zig", "The zig that runs the table, for its own rows (default: none, they are skipped)");
    const runner = b.addExecutable(.{
        .name = "table-runner",
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/table/runner.zig"),
            .target = b.graph.host,
            .optimize = .Debug,
            .imports = &.{.{ .name = "ztc", .module = b.createModule(.{
                .root_source_file = b.path("src/root.zig"),
                .target = b.graph.host,
                .optimize = .Debug,
            }) }},
        }),
    });
    const table = b.addRunArtifact(runner);
    table.addDirectoryArg(b.path("tests/table"));
    if (zig) |z| table.addArg(@tagName(z));
    // the .zon files are read at run time: run every time
    table.has_side_effects = true;
    test_step.dependOn(&table.step);
}
