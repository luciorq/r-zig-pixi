//! The last steps of the conda packages (register M-10, M-13), after
//! rattler-build wrote them. Its own build root, as the recommended
//! packages' is: it needs no R source and none of R's build options.
//!   zig build --build-file zigbuild/conda/build.zig finish \
//!     -Dconda-dir=<rattler-build's --output-dir> -Depoch=<seconds> \
//!     [-Dmap=OLD=NEW ...] [-Dcanonicalize=false]
//! runs, on every <subdir>/*.conda below -Dconda-dir:
//!   - check-macho-relocatable (zigbuild/tools/check_macho_relocatable.zig,
//!     the M-13 tripwire): an absolute rpath or dylib path in a Mach-O
//!     file fails the step (a package without Mach-O files passes);
//!   - then canonicalize-conda, zig-toolchain-core's (its release, named
//!     in build.zig.zon here; tools/canonicalize-conda; README.md there has what it rewrites):
//!     each package is rewritten in place, byte for byte the same on any
//!     host for the same payload, with -Depoch as every time in it and
//!     each -Dmap prefix replaced in about.json and the rendered recipe;
//!   - last, conda-reindex (zigbuild/tools/conda_reindex.zig) on each
//!     subdir: its repodata.json, which rattler-build wrote, gets the new
//!     sha256, md5 and size, and the epoch as timestamp, so the directory
//!     stays a channel (scripts/conda-consume.sh installs from it;
//!     recipe/emscripten-wasm32's --exclude-newer solve takes its
//!     r-zig-slim).
//! canonicalize-conda links libzstd from zig-zstd (libs-zig-pixi's static,
//! multithreaded libzstd), found in the env's zig-libs sub-prefix
//! (<env>/zig-libs/<triple>, Windows <env>/Library/zig-libs/<triple>) or
//! given as -Dzig-libs. `guard -Dguard-dir=<dir>/<subdir>`: the publish
//! guard (zigbuild/tools/conda_provenance.zig). `test` runs the tools'
//! unit tests, and conda-stage's (stage.zig: the recipe's build, which the
//! root build.zig's `zig build conda` runs before rattler-build writes the
//! packages).
//! scripts/conda-package.sh (pixi run -e pkg conda-package) runs `finish`.
const std = @import("std");
const mem = std.mem;

pub fn build(b: *std.Build) !void {
    const io = b.graph.io;
    const target = b.standardTargetOptions(.{});

    const check_mod = b.createModule(.{
        .root_source_file = b.path("../tools/check_macho_relocatable.zig"),
        .target = target,
        .optimize = .ReleaseSafe,
    });
    const check = b.addExecutable(.{ .name = "check-macho-relocatable", .root_module = check_mod });
    b.installArtifact(check);
    const test_step = b.step("test", "Run the unit tests of check-macho-relocatable, conda-provenance, conda-reindex and conda-stage");
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("../tools/check_macho_relocatable.zig"),
            .target = b.graph.host,
        }),
    })).step);

    // conda-provenance, the publish guard (register M-17, M17-2):
    // `guard -Dguard-dir=dist/conda/<subdir>` checks every .conda there
    // (the conda-publish task runs it before its upload)
    const prov = b.addExecutable(.{
        .name = "conda-provenance",
        .root_module = b.createModule(.{
            .root_source_file = b.path("../tools/conda_provenance.zig"),
            .target = target,
            .optimize = .ReleaseSafe,
        }),
    });
    b.installArtifact(prov);
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("../tools/conda_provenance.zig"),
            .target = b.graph.host,
        }),
    })).step);
    // conda-reindex, the finish step's last
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("../tools/conda_reindex.zig"),
            .target = b.graph.host,
        }),
    })).step);
    // conda-stage (stage.zig), which the root build.zig's `conda` step runs
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("stage.zig"),
            .target = b.graph.host,
        }),
    })).step);
    const guard = b.step("guard", "Refuse a package with zig-built files whose PROVENANCE.txt does not name upstream zig (-Dguard-dir)");
    if (b.option([]const u8, "guard-dir", "A subdir of packages for the guard step (dist/conda/<subdir>)")) |gdir| {
        b.graph.poisonCache();
        const run = b.addRunArtifact(prov);
        run.has_side_effects = true;
        run.stdio = .inherit;
        var n: usize = 0;
        var d = try std.Io.Dir.cwd().openDir(io, gdir, .{ .iterate = true });
        defer d.close(io);
        var it = d.iterate();
        while (try it.next(io)) |f| {
            if (f.kind != .file or !mem.endsWith(u8, f.name, ".conda")) continue;
            run.addArg(b.pathJoin(&.{ gdir, f.name }));
            n += 1;
        }
        if (n == 0) guard.dependOn(&b.addFail(b.fmt("no .conda in {s}", .{gdir})).step) else guard.dependOn(&run.step);
    } else guard.dependOn(&b.addFail("pass -Dguard-dir=dist/conda/<subdir>").step);

    const finish = b.step("finish", "Check every package's Mach-O paths, then canonicalize it (-Dconda-dir, -Depoch)");
    const conda_dir = b.option([]const u8, "conda-dir", "rattler-build's --output-dir: its <subdir>/*.conda are checked and canonicalized");
    const epoch = b.option([]const u8, "epoch", "canonicalize-conda's --epoch: every time in the packages, in seconds (the release's SOURCE_DATE_EPOCH)");
    const maps = b.option([]const []const u8, "map", "canonicalize-conda's --map OLD=NEW, as many as needed") orelse &.{};
    const canonicalize = b.option(bool, "canonicalize", "Canonicalize the packages after the check (default: true)") orelse true;
    const zig_libs_opt = b.option([]const u8, "zig-libs", "A zig-libs sub-prefix with lib/libzstd.a (default: the env's, from CONDA_PREFIX)");

    // The packages are listed at configure time: nothing the configure
    // cache can see.
    b.graph.poisonCache();
    const dir = conda_dir orelse {
        finish.dependOn(&b.addFail("pass -Dconda-dir=<rattler-build's --output-dir> (scripts/conda-package.sh does)").step);
        return;
    };

    var canon_exe: ?*std.Build.Step.Compile = null;
    if (canonicalize) {
        const zig_libs = zig_libs_opt orelse findZigLibs(b, io) orelse {
            finish.dependOn(&b.addFail("no <env>/zig-libs/<triple>/lib/libzstd.a (zig-zstd) for canonicalize-conda: pass -Dzig-libs, or -Dcanonicalize=false").step);
            return;
        };
        const exe = b.addExecutable(.{
            .name = "canonicalize-conda",
            .root_module = b.createModule(.{
                .root_source_file = b.dependency("zig_toolchain_core", .{}).path("tools/canonicalize-conda/main.zig"),
                .target = target,
                .optimize = .ReleaseSafe,
                .link_libc = true,
            }),
        });
        exe.root_module.addObjectFile(.{ .cwd_relative = b.pathJoin(&.{ zig_libs, "lib", "libzstd.a" }) });
        b.installArtifact(exe);
        canon_exe = exe;
    }
    if (canonicalize and epoch == null) {
        finish.dependOn(&b.addFail("pass -Depoch=<seconds> (scripts/conda-package.sh does)").step);
        return;
    }
    const epoch_ms: u64 = if (epoch) |e| (std.fmt.parseInt(u64, e, 10) catch {
        finish.dependOn(&b.addFail(b.fmt("-Depoch={s}: not a number of seconds", .{e})).step);
        return;
    }) * 1000 else 0;

    const reindex = b.addExecutable(.{
        .name = "conda-reindex",
        .root_module = b.createModule(.{
            .root_source_file = b.path("../tools/conda_reindex.zig"),
            .target = target,
            .optimize = .ReleaseSafe,
        }),
    });
    b.installArtifact(reindex);

    const subdirs = try listPackages(b, io, dir);
    if (subdirs.len == 0) {
        finish.dependOn(&b.addFail(b.fmt("no <subdir>/*.conda below {s}", .{dir})).step);
        return;
    }
    for (subdirs) |sub| {
        // the subdir's repodata.json, rattler-build's, after its packages
        // changed (conda-reindex)
        const run_index = b.addRunArtifact(reindex);
        run_index.setName(b.fmt("conda-reindex {s}", .{std.fs.path.basename(sub.path)}));
        run_index.has_side_effects = true;
        run_index.stdio = .inherit;
        run_index.addArg(sub.path);
        // the records' time, as canonicalize-conda writes it into each
        // package's info/index.json (epoch * 1000)
        if (canon_exe != null) run_index.addArg(b.fmt("--timestamp={d}", .{epoch_ms}));
        finish.dependOn(&run_index.step);
        for (sub.pkgs) |pkg| {
            const run_check = b.addRunArtifact(check);
            run_check.setName(b.fmt("check-macho-relocatable {s}", .{std.fs.path.basename(pkg)}));
            run_check.has_side_effects = true;
            run_check.addArg(pkg);
            // its OK line on stderr, as the reference prints it
            run_check.stdio = .inherit;
            if (canon_exe) |exe| {
                const run = b.addRunArtifact(exe);
                run.setName(b.fmt("canonicalize-conda {s}", .{std.fs.path.basename(pkg)}));
                run.has_side_effects = true;
                run.stdio = .inherit;
                run.addArgs(&.{ "--epoch", epoch.? });
                for (maps) |m| run.addArgs(&.{ "--map", m });
                run.addArg(pkg);
                run.step.dependOn(&run_check.step);
                run_index.step.dependOn(&run.step);
            } else run_index.step.dependOn(&run_check.step);
        }
    }
}

/// The env's zig-libs sub-prefix that holds lib/libzstd.a, or null.
fn findZigLibs(b: *std.Build, io: std.Io) ?[]const u8 {
    const conda = b.graph.environ_map.get("CONDA_PREFIX") orelse return null;
    const windows = b.graph.host.result.os.tag == .windows;
    const base = b.pathJoin(if (windows) &.{ conda, "Library", "zig-libs" } else &.{ conda, "zig-libs" });
    var d = std.Io.Dir.cwd().openDir(io, base, .{ .iterate = true }) catch return null;
    defer d.close(io);
    var it = d.iterate();
    while (it.next(io) catch return null) |e| {
        if (e.kind != .directory) continue;
        const p = b.pathJoin(&.{ base, e.name });
        std.Io.Dir.cwd().access(io, b.pathJoin(&.{ p, "lib", "libzstd.a" }), .{}) catch continue;
        return p;
    }
    return null;
}

const Subdir = struct { path: []const u8, pkgs: []const []const u8 };

/// <dir>/<subdir>/*.conda, sorted: rattler-build's subdirs (linux-64,
/// noarch, ...) that hold a package, not its bld/, src_cache/ or
/// build_cache/.
fn listPackages(b: *std.Build, io: std.Io, dir: []const u8) ![]const Subdir {
    var out: std.ArrayList(Subdir) = .empty;
    var top = try std.Io.Dir.cwd().openDir(io, dir, .{ .iterate = true });
    defer top.close(io);
    var it = top.iterate();
    while (try it.next(io)) |sub| {
        if (sub.kind != .directory) continue;
        var sd = top.openDir(io, sub.name, .{ .iterate = true }) catch continue;
        defer sd.close(io);
        var pkgs: std.ArrayList([]const u8) = .empty;
        var sit = sd.iterate();
        while (try sit.next(io)) |f| {
            if (f.kind == .file and mem.endsWith(u8, f.name, ".conda"))
                try pkgs.append(b.allocator, b.pathJoin(&.{ dir, sub.name, f.name }));
        }
        if (pkgs.items.len == 0) continue;
        mem.sort([]const u8, pkgs.items, {}, lessThan);
        try out.append(b.allocator, .{ .path = b.pathJoin(&.{ dir, sub.name }), .pkgs = pkgs.items });
    }
    return out.items;
}

fn lessThan(_: void, x: []const u8, y: []const u8) bool {
    return mem.lessThan(u8, x, y);
}
