//! wasm-tree: a wasm R_HOME's R-level part, or the cross R, from a linux-64
//! r-zig of the same R version (the host tree).
//!
//!   wasm-tree target <host R_HOME> <out dir> <Rscript> <platform> <package>...
//!   wasm-tree cross  <host R_HOME> <out dir> <bin out dir> <launchers dir>
//!                    <R_HOME name> <subdir> <platform> <package>...
//!
//! `target` (S11-D4; feat-wasm W-F12): R's
//! build-time R steps (base packages' R code, help, the byte-compiled
//! lazy-load databases) give the same files on every platform, so the
//! host's are the wasm R's. Left out:
//! - what is native: every ELF file (libR, the BLAS, the base packages'
//!   DLLs, the front ends) and bin/toolchain (rzig, a linux program);
//! - the host's platform facts: include/Rconfig.h (64-bit sizes; the
//!   target's comes from zigbuild/config) and etc/'s compile and link
//!   files (Makeconf, Rcmd_environ, r-zig.cmake, ldpaths, javaconf);
//! - packages that are not R's own: library/ keeps the packages named on
//!   the command line (rspec's base packages), not what conda or
//!   install.packages() put into the host's library;
//! - the add-ons' files (zigbuild/addons.tsv: the cairo device, the
//!   message catalogs, tcltk), in both modes: a cross target has none of
//!   them (its config set has no cairo, NLS or Tcl/Tk), and the cross R is
//!   beside r-zig-base alone, so its tree is the same from a host that has
//!   the add-ons and from one that has not (runtime-capabilities RC-D30).
//! etc/Renviron's R_PLATFORM names the target, set outright (S11-D24). zigbuild/emscripten.zig
//! installs the wasm modules over the result. Then the Built field of
//! those packages that have native code names the wasm platform, as an R
//! built for wasm would have written it (rzig's built.zig: DESCRIPTION
//! edited here, Meta/package.rds by the host's Rscript). Metadata only:
//! R 4.6's library() has its unix platform check commented out
//! (base/R/library.R), so nothing refuses the host's (S11-F16).
//!
//! `cross` (S11-D14): the R that builds packages for the target, on
//! linux-64. It is the host R, native files and all (it runs there: its R
//! code installs the packages), with the target's facts in place of the
//! host's: R_PLATFORM, the target's include/Rconfig.h (installed by
//! zigbuild/emscripten.zig, as bin/toolchain's cross rzig and
//! etc/Rcmd_environ are), and etc/Makeconf with `cross_makeconf`'s values.
//! Its compilers are the Makeconf's `$(R_HOME)/bin/toolchain/zig-cc` and
//! the rest, as in every r-zig: the cross rzig there compiles for the
//! target. Left out besides: etc/r-zig.cmake (the host's CMake toolchain;
//! zigbuild/emscripten.zig installs the target's) and the library's other
//! packages. The cross R is installed beside the environment's own R, at
//! <R_HOME name> (lib/R-<subdir>, S11-D21), so its launchers name that
//! directory: R_HOME's bin/Rscript and, into <bin out dir>, the
//! environment's bin/R-<subdir> and bin/Rscript-<subdir>, made from
//! build.zig's launchers (<launchers dir>/R and Rscript, `launchers`).
const std = @import("std");
const Io = std.Io;
const Dir = Io.Dir;
const mem = std.mem;

const built = @import("rzig_built");
const addons = @import("addons");

/// The add-on table (zigbuild/addons.tsv), the linux rows: the host R is
/// a linux-64 r-zig, with R_HOME at lib/R
const addons_tsv = @embedFile("addons_tsv");

pub fn main(init: std.process.Init) !u8 {
    const arena = init.arena.allocator();
    const io = init.io;
    const args = try init.minimal.args.toSlice(arena);
    const usage = "usage: wasm-tree target <host R_HOME> <out dir> <Rscript> <platform> <package>...\n" ++
        "       wasm-tree cross <host R_HOME> <out dir> <bin out dir> <launchers dir> <R_HOME name> <subdir> <platform> <package>...\n";
    const mode: Mode = if (args.len >= 2) std.meta.stringToEnum(Mode, args[1]) orelse {
        std.debug.print("error: wasm-tree: mode {s}: target or cross\n{s}", .{ args[1], usage });
        return 2;
    } else {
        std.debug.print("{s}", .{usage});
        return 2;
    };
    const fixed: usize = switch (mode) {
        .target => 6,
        .cross => 9,
    };
    if (args.len < fixed + 1) {
        std.debug.print("{s}", .{usage});
        return 2;
    }
    const src = args[2];
    const dst = args[3];
    const rscript = if (mode == .target) args[4] else "";
    const platform = args[fixed - 1];
    const pkgs = args[fixed..];
    const cwd = Dir.cwd();
    try cwd.deleteTree(io, dst);
    try cwd.createDirPath(io, dst);
    var from = cwd.openDir(io, src, .{ .iterate = true }) catch |err| {
        std.debug.print("error: wasm-tree: the host R_HOME {s}: {t}\n", .{ src, err });
        return 1;
    };
    defer from.close(io);
    var to = try cwd.openDir(io, dst, .{});
    defer to.close(io);
    const table = addons.parseTable(arena, addons_tsv, .linux, "") catch |err| {
        std.debug.print("error: wasm-tree: zigbuild/addons.tsv: {t}\n", .{err});
        return 1;
    };
    var kept: usize = 0;
    var native: usize = 0;
    var addon_files: usize = 0;
    var w = try from.walk(arena);
    defer w.deinit();
    while (try w.next(io)) |e| {
        if (under(e.path, "bin/toolchain")) continue;
        if (for (switch (mode) {
            .target => &left_out,
            .cross => &left_out_cross,
        }) |l| {
            if (mem.eql(u8, e.path, l)) break true;
        } else false) continue;
        if (addons.addonOf(table, try std.fmt.allocPrint(arena, "lib/R/{s}", .{e.path}), null) != null) {
            if (e.kind == .file) addon_files += 1;
            continue;
        }
        if (mem.startsWith(u8, e.path, "library/")) {
            const rest = e.path["library/".len..];
            const name = rest[0 .. mem.indexOfScalar(u8, rest, '/') orelse rest.len];
            if (for (pkgs) |p| {
                if (mem.eql(u8, p, name)) break false;
            } else true) continue;
        }
        switch (e.kind) {
            .directory => try to.createDirPath(io, e.path),
            .file => {
                if (try isElf(io, e.dir, e.basename)) {
                    native += 1;
                    if (mode == .target) continue;
                }
                const st = try e.dir.statFile(io, e.basename, .{ .follow_symlinks = false });
                if (mem.eql(u8, e.path, "etc/Renviron")) {
                    const text = try e.dir.readFileAlloc(io, e.basename, arena, .limited(1 << 20));
                    try to.writeFile(io, .{ .sub_path = e.path, .data = try withPlatform(arena, text, platform, mode == .cross) });
                } else if (mode == .cross and mem.eql(u8, e.path, "etc/Makeconf")) {
                    const text = try e.dir.readFileAlloc(io, e.basename, arena, .limited(1 << 20));
                    try to.writeFile(io, .{ .sub_path = e.path, .data = try crossMakeconf(arena, text) });
                } else try e.dir.copyFile(e.basename, to, e.path, io, .{ .permissions = userWritable(st.permissions), .make_path = true });
                kept += 1;
            },
            else => {
                std.debug.print("error: wasm-tree: {s}/{s} is a {t}, not a file or directory\n", .{ src, e.path, e.kind });
                return 1;
            },
        }
    }
    if (native == 0) {
        std.debug.print("error: wasm-tree: {s} has no native file: not an R_HOME\n", .{src});
        return 1;
    }
    if (mode == .cross) {
        try launchers(io, arena, to, args[4], args[5], args[6], args[7]);
        std.debug.print("wasm-tree: the cross R, {d} files from {s} ({d} native; {d} add-on files left out), and its launchers\n", .{ kept, src, native, addon_files });
        return 0;
    }
    const lib = try std.fmt.allocPrint(arena, "{s}/library", .{dst});
    var lib_dir = try cwd.openDir(io, lib, .{});
    defer lib_dir.close(io);
    var argv: std.ArrayList([]const u8) = .empty;
    try argv.appendSlice(arena, &.{ rscript, "--vanilla", "-e", built.rds_script, lib, platform });
    for (pkgs) |p| if (try built.rewriteDescription(io, arena, lib_dir, p, platform)) try argv.append(arena, p);
    var child = try std.process.spawn(io, .{ .argv = argv.items });
    switch (try child.wait(io)) {
        .exited => |code| if (code != 0) {
            std.debug.print("error: wasm-tree: {s} (the Built rewrite) exited with {d}\n", .{ rscript, code });
            return 1;
        },
        else => return 1,
    }
    std.debug.print("wasm-tree: {d} files from {s}, {d} native ones left out\n", .{ kept, src, native });
    return 0;
}

const Mode = enum { target, cross };

/// The host's files with platform facts (the top of this file)
const left_out = [_][]const u8{ "include/Rconfig.h", "etc/Makeconf", "etc/Rcmd_environ", "etc/r-zig.cmake", "etc/ldpaths", "etc/javaconf" };
/// The cross R's: what zigbuild/emscripten.zig installs for the target,
/// the host's CMake toolchain, and bin/Rscript (`launchers` writes it)
const left_out_cross = [_][]const u8{ "include/Rconfig.h", "etc/Rcmd_environ", "etc/r-zig.cmake", "bin/Rscript" };

/// The cross R's Makeconf values that are the target's, not the host's
/// (S11-D14). R.wasm, the main module, exports R, the BLAS, LAPACK and the
/// Fortran runtime (S11-F8), so a package's side module links none of
/// them (S11-F18): no -lR, -lRblas, -lRlapack or FLIBS, no libraries R
/// itself links (LIBS) and no main-program flags. No OpenMP: Emscripten
/// has no threads here. No Tcl/Tk. DYLIB_LDFLAGS without the host's
/// -fopenmp. The compilers stay: bin/toolchain's cross rzig compiles for
/// the target, and turns -shared into a side module (rzig's emscripten.zig).
const cross_makeconf = [_][2][]const u8{
    .{ "LIBR", "" },
    .{ "LIBR0", "" },
    .{ "STATIC_LIBR", "" },
    .{ "BLAS_LIBS", "" },
    .{ "LAPACK_LIBS", "" },
    .{ "FLIBS", "" },
    .{ "LIBS", "" },
    .{ "MAIN_LDFLAGS", "" },
    .{ "DYLIB_LDFLAGS", "-shared" },
    .{ "SHLIB_OPENMP_CFLAGS", "" },
    .{ "SHLIB_OPENMP_CXXFLAGS", "" },
    .{ "SHLIB_OPENMP_FFLAGS", "" },
    .{ "TCLTK_CPPFLAGS", "" },
    .{ "TCLTK_LIBS", "" },
};

/// The host's Makeconf with each `cross_makeconf` key's line set to its
/// value; error.NoMakeconfKey when the host's has no such line.
fn crossMakeconf(a: mem.Allocator, text: []const u8) ![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(a);
    var seen: [cross_makeconf.len]bool = @splat(false);
    var lines = mem.splitScalar(u8, text, '\n');
    var first = true;
    line: while (lines.next()) |line| {
        if (!first) try out.append(a, '\n');
        first = false;
        for (cross_makeconf, 0..) |kv, i| {
            if (mem.startsWith(u8, line, kv[0]) and mem.startsWith(u8, line[kv[0].len..], " =")) {
                try out.print(a, "{s} = {s}", .{ kv[0], kv[1] });
                seen[i] = true;
                continue :line;
            }
        }
        try out.appendSlice(a, line);
    }
    for (seen, 0..) |ok, i| if (!ok) {
        std.debug.print("error: wasm-tree: the host's Makeconf has no {s} line\n", .{cross_makeconf[i][0]});
        return error.NoMakeconfKey;
    };
    return out.toOwnedSlice(a);
}

test crossMakeconf {
    var in: std.ArrayList(u8) = .empty;
    defer in.deinit(std.testing.allocator);
    try in.appendSlice(std.testing.allocator, "CC = $(R_HOME)/bin/toolchain/zig-cc -std=gnu23\nLIBR0 = -L\"$(R_HOME)/lib\"\n");
    for (cross_makeconf) |kv| if (!mem.eql(u8, kv[0], "LIBR0")) try in.print(std.testing.allocator, "{s} = host\n", .{kv[0]});
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const got = try crossMakeconf(arena.allocator(), in.items);
    try std.testing.expect(mem.startsWith(u8, got, "CC = $(R_HOME)/bin/toolchain/zig-cc -std=gnu23\nLIBR0 = \n"));
    try std.testing.expect(mem.indexOf(u8, got, "LIBR = \n") != null);
    try std.testing.expect(mem.indexOf(u8, got, "DYLIB_LDFLAGS = -shared\n") != null);
    try std.testing.expect(mem.indexOf(u8, got, "host") == null);
    try std.testing.expectError(error.NoMakeconfKey, crossMakeconf(arena.allocator(), "CC = x\n"));
}

/// The cross R's launchers, build.zig's (zigbuild/launchers) with lib/R
/// replaced by `home`, executable: R_HOME's bin/Rscript in `to`, and
/// R-<subdir> and Rscript-<subdir> in the directory `bin_out`
fn launchers(io: Io, a: mem.Allocator, to: Dir, bin_out: []const u8, dir: []const u8, home: []const u8, subdir: []const u8) !void {
    const cwd = Dir.cwd();
    try cwd.deleteTree(io, bin_out);
    try cwd.createDirPath(io, bin_out);
    var from = try cwd.openDir(io, dir, .{});
    defer from.close(io);
    var bin = try cwd.openDir(io, bin_out, .{});
    defer bin.close(io);
    const r = try launcherText(a, try from.readFileAlloc(io, "R", a, .limited(1 << 20)), .r, home);
    const rscript = try launcherText(a, try from.readFileAlloc(io, "Rscript", a, .limited(1 << 20)), .rscript, home);
    const exe: Io.Dir.CreateFileOptions = .{ .permissions = .executable_file };
    try to.writeFile(io, .{ .sub_path = "bin/Rscript", .data = rscript, .flags = exe });
    try bin.writeFile(io, .{ .sub_path = try std.fmt.allocPrint(a, "R-{s}", .{subdir}), .data = r, .flags = exe });
    try bin.writeFile(io, .{ .sub_path = try std.fmt.allocPrint(a, "Rscript-{s}", .{subdir}), .data = rscript, .flags = exe });
}

const Launcher = enum { r, rscript };

/// A launcher's text with its lib/R lines naming `home`; each string
/// replaced must be there once, so a changed launcher stops the build
fn launcherText(a: mem.Allocator, text: []const u8, which: Launcher, home: []const u8) ![]const u8 {
    const pairs: []const [2][]const u8 = switch (which) {
        .r => &.{.{ "\"$here/../lib/R/bin/R\"", try std.fmt.allocPrint(a, "\"$here/../{s}/bin/R\"", .{home}) }},
        .rscript => &.{
            .{ "  */lib/R/bin) ", try std.fmt.allocPrint(a, "  */{s}/bin) ", .{home}) },
            .{ "\"$here/../lib/R\"", try std.fmt.allocPrint(a, "\"$here/../{s}\"", .{home}) },
        },
    };
    var out = text;
    for (pairs) |pr| {
        if (mem.count(u8, out, pr[0]) != 1) {
            std.debug.print("error: wasm-tree: the launcher has not one `{s}`\n", .{pr[0]});
            return error.LauncherChanged;
        }
        out = try mem.replaceOwned(u8, a, out, pr[0], pr[1]);
    }
    return out;
}

test launcherText {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const r = try launcherText(a, "#!/bin/sh\nhere=x\nexec \"$here/../lib/R/bin/R\" \"$@\"\n", .r, "lib/R-emscripten-wasm32");
    try std.testing.expectEqualStrings("#!/bin/sh\nhere=x\nexec \"$here/../lib/R-emscripten-wasm32/bin/R\" \"$@\"\n", r);
    const rs = try launcherText(a, "case \"$here\" in\n  */lib/R/bin) home=\"${here%/bin}\" ;;\n  *)           home=\"$(cd -P \"$here/../lib/R\" && pwd)\" ;;\nesac\n", .rscript, "lib/R-emscripten-wasm32");
    try std.testing.expectEqualStrings("case \"$here\" in\n  */lib/R-emscripten-wasm32/bin) home=\"${here%/bin}\" ;;\n  *)           home=\"$(cd -P \"$here/../lib/R-emscripten-wasm32\" && pwd)\" ;;\nesac\n", rs);
    try std.testing.expectError(error.LauncherChanged, launcherText(a, "exec R\n", .r, "lib/R-x"));
}

fn under(path: []const u8, dir: []const u8) bool {
    return mem.eql(u8, path, dir) or (mem.startsWith(u8, path, dir) and path.len > dir.len and path[dir.len] == '/');
}

/// etc/Renviron with the target's R_PLATFORM, set outright,
/// R_PLATFORM='<platform>', not R's ${R_PLATFORM-'<platform>'} default
/// (S11-D24): an R started by another R inherits that R's R_PLATFORM,
/// which these trees' platform never is (a cross R started from the
/// host's R session said x86_64-pc-linux-gnu). The cross R's
/// CMAKE_TOOLCHAIN_FILE likewise, its own etc/r-zig.cmake outright
/// (`cmake`): an inherited one is the host R's, which compiles for the
/// host.
fn withPlatform(a: mem.Allocator, text: []const u8, platform: []const u8, cmake: bool) ![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(a);
    var found = false;
    var found_cmake = false;
    var lines = mem.splitScalar(u8, text, '\n');
    var first = true;
    while (lines.next()) |line| {
        if (!first) try out.append(a, '\n');
        first = false;
        if (mem.startsWith(u8, line, "R_PLATFORM=")) {
            try out.print(a, "R_PLATFORM='{s}'", .{platform});
            found = true;
        } else if (cmake and mem.startsWith(u8, line, cmake_line)) {
            try out.appendSlice(a, "CMAKE_TOOLCHAIN_FILE=${R_ZIG_CMAKE_TOOLCHAIN_FILE}");
            found_cmake = true;
        } else try out.appendSlice(a, line);
    }
    if (!found) return error.NoRPlatformLine;
    if (cmake and !found_cmake) return error.NoCmakeToolchainLine;
    return out.toOwnedSlice(a);
}

/// The host's etc/Renviron line (zigbuild/tools/environ.zig's default
/// with the helper R_ZIG_CMAKE_TOOLCHAIN_FILE)
const cmake_line = "CMAKE_TOOLCHAIN_FILE=${CMAKE_TOOLCHAIN_FILE-${R_ZIG_CMAKE_TOOLCHAIN_FILE}}";

test withPlatform {
    const host = "A=1\nR_PLATFORM=${R_PLATFORM-'x86_64-pc-linux-gnu'}\nB=2\nR_ZIG_CMAKE_TOOLCHAIN_FILE=${R_HOME}/etc/r-zig.cmake\n" ++ cmake_line ++ "\n";
    const got = try withPlatform(std.testing.allocator, host, "wasm32-unknown-emscripten", false);
    defer std.testing.allocator.free(got);
    try std.testing.expectEqualStrings("A=1\nR_PLATFORM='wasm32-unknown-emscripten'\nB=2\nR_ZIG_CMAKE_TOOLCHAIN_FILE=${R_HOME}/etc/r-zig.cmake\n" ++ cmake_line ++ "\n", got);
    const cross = try withPlatform(std.testing.allocator, host, "wasm32-unknown-emscripten", true);
    defer std.testing.allocator.free(cross);
    try std.testing.expectEqualStrings("A=1\nR_PLATFORM='wasm32-unknown-emscripten'\nB=2\nR_ZIG_CMAKE_TOOLCHAIN_FILE=${R_HOME}/etc/r-zig.cmake\nCMAKE_TOOLCHAIN_FILE=${R_ZIG_CMAKE_TOOLCHAIN_FILE}\n", cross);
    try std.testing.expectError(error.NoCmakeToolchainLine, withPlatform(std.testing.allocator, "R_PLATFORM=x\n", "p", true));
    try std.testing.expectError(error.NoRPlatformLine, withPlatform(std.testing.allocator, "A=1\n", "p", false));
}

fn isElf(io: Io, dir: Dir, name: []const u8) !bool {
    var f = try dir.openFile(io, name, .{});
    defer f.close(io);
    var buf: [4]u8 = undefined;
    const n = try f.readPositionalAll(io, &buf, 0);
    return n == 4 and mem.eql(u8, &buf, "\x7fELF");
}

fn userWritable(p: Io.File.Permissions) Io.File.Permissions {
    return .fromMode(p.toMode() | 0o200);
}
