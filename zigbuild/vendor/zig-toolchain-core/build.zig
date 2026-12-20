//! zig-toolchain-core: the compiler-wrapper rules, link shims and checks
//! shared by libs-zig-pixi, r-zig-pixi and flang-pixi.
//!
//!   zig build          the link shims, under zig-out/lib/<target>/
//!   zig build test     unit tests, the dso_fini test (linux-gnu hosts),
//!                      plus the shim test program for x86_64-windows-gnu
//!                      under zig-out/bin/ (run it on Windows: it prints
//!                      "lib_run=7" and "ok")
const std = @import("std");

/// For a dependent's build script (`@import("<its name for this
/// package>")` with this tree as a dependency in its build.zig.zon): the
/// target table and the Emscripten rule group's values, which need
/// nothing of the build. root.zig re-exports the same files for modules.
pub const targets = @import("src/targets.zig");
pub const emscripten = @import("src/emscripten.zig");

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

    // the dso_fini shim (src/shim/dso_fini.zig), as one object per
    // linux arch, built as the setjmp shim, position independent
    for ([_]std.Target.Cpu.Arch{ .x86_64, .aarch64 }) |arch| {
        const linux = b.resolveTargetQuery(.{ .cpu_arch = arch, .os_tag = .linux, .abi = .gnu });
        b.getInstallStep().dependOn(&b.addInstallFile(
            dsoFini(b, linux).getEmittedBin(),
            b.fmt("lib/{t}-linux-gnu/dso_fini.o", .{arch}),
        ).step);
    }

    // its test (tests/dso_fini/), on linux-gnu hosts: a C++ shared library
    // linked with the shim runs its static destructor at dlclose, one
    // linked without it does not. The target is named (the host's arch,
    // linux-gnu), not native: for the native target zig links the host's
    // own libc and crtbeginS.o, which a wrapper's named target never gets
    if (b.graph.host.result.os.tag == .linux and b.graph.host.result.abi.isGnu()) {
        const host = b.resolveTargetQuery(.{ .cpu_arch = b.graph.host.result.cpu.arch, .os_tag = .linux, .abi = .gnu });
        const prog_dl = b.addExecutable(.{
            .name = "dso-fini-test",
            .root_module = b.createModule(.{
                .target = host,
                .optimize = optimize,
                .link_libc = true,
            }),
        });
        prog_dl.root_module.addCSourceFile(.{ .file = b.path("tests/dso_fini/main.c") });
        prog_dl.root_module.linkSystemLibrary("dl", .{});
        const fini = dsoFini(b, host);
        for ([_]bool{ true, false }) |with| {
            const lib = b.addLibrary(.{
                .name = if (with) "dso-fini-with" else "dso-fini-without",
                .linkage = .dynamic,
                .root_module = b.createModule(.{
                    .target = host,
                    .optimize = optimize,
                    .link_libcpp = true,
                }),
            });
            // the shim first, where gcc puts crtbeginS.o
            if (with) lib.root_module.addObject(fini);
            lib.root_module.addCSourceFile(.{ .file = b.path("tests/dso_fini/lib.cpp") });
            const run = b.addRunArtifact(prog_dl);
            run.addArtifactArg(lib);
            run.addArg(if (with) "ran" else "not-run");
            run.expectExitCode(0);
            test_step.dependOn(&run.step);
        }
    }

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

    // the canonicalizer (tools/canonicalize-conda, register M-10): its
    // pure-Zig parts are always tested; the program and the fixture test
    // link libzstd, a static one built with ZSTD_MULTITHREAD_SUPPORT for
    // the target, taken from a zig-libs sub-prefix (zig-zstd:
    // -Dzig-libs=<env>/zig-libs/<triple>, or <env>/Library/zig-libs/<triple>
    // on Windows)
    const canon_unit = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tools/canonicalize-conda/unit_test.zig"),
            .target = b.graph.host,
            .optimize = .Debug,
        }),
    });
    test_step.dependOn(&b.addRunArtifact(canon_unit).step);
    if (b.option([]const u8, "zig-libs", "A zig-libs sub-prefix with lib/libzstd.a (zig-zstd), for canonicalize-conda")) |zig_libs| {
        const target = b.standardTargetOptions(.{});
        const libzstd: std.Build.LazyPath = .{ .cwd_relative = b.pathJoin(&.{ zig_libs, "lib", "libzstd.a" }) };
        const canon = b.addExecutable(.{
            .name = "canonicalize-conda",
            .root_module = b.createModule(.{
                .root_source_file = b.path("tools/canonicalize-conda/main.zig"),
                .target = target,
                .optimize = .ReleaseSafe,
                .link_libc = true,
            }),
        });
        canon.root_module.addObjectFile(libzstd);
        b.installArtifact(canon);
        const fixture = b.addTest(.{
            .root_module = b.createModule(.{
                .root_source_file = b.path("tools/canonicalize-conda/fixture_test.zig"),
                .target = b.graph.host,
                .optimize = .ReleaseSafe,
                .link_libc = true,
            }),
        });
        fixture.root_module.addObjectFile(libzstd);
        test_step.dependOn(&b.addRunArtifact(fixture).step);
    }
}

/// src/shim/dso_fini.zig as one object for a linux-gnu target: ReleaseSmall,
/// stripped, position independent (it goes into shared libraries)
fn dsoFini(b: *std.Build, target: std.Build.ResolvedTarget) *std.Build.Step.Compile {
    return b.addObject(.{
        .name = "dso_fini",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/shim/dso_fini.zig"),
            .target = target,
            .optimize = .ReleaseSmall,
            .strip = true,
            .pic = true,
        }),
    });
}
