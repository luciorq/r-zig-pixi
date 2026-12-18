//! vendor: the env's shared libraries R's binaries need, copied into the
//! installed tree, so it runs on its own (feat-no-host-paths F1.3, F1.7:
//! the tree zig build installs is the tree that ships, on every OS, and
//! every check runs on it). build.zig runs it twice (b15-rzig RV7; it
//! replaced scripts/vendor-libs.sh):
//!
//!   vendor remove <prefix> <env> [--os <os>] [--r-arch <arch>]
//!   vendor copy <prefix> <env> [--os <os>] [--r-arch <arch>] [--omp] [--strip <strip>]
//!   vendor omp <prefix> <env> [--os <os>] [--r-arch <arch>]
//!   vendor lapack-names [--expect <list>] <fortran file>...
//!
//! remove, before the bootstrap: what an earlier run copied, recognised
//! by name (`vendored`): unix, every file or link directly in
//! <prefix>/lib (R's build installs only directories there) whose name
//! the env's lib/ has; Windows, every DLL in R_HOME/bin/x64
//! (<prefix>/Library/lib/R/bin/x64, beside R's own DLLs, none of which has
//! a namesake in the env) whose name the env's Library/bin has. bin/x64 is
//! bin$(R_ARCH) on x86_64; --r-arch none names aarch64's R_HOME/bin, which
//! has no sub-architecture. The build
//! runs R from the tree, and a copy there comes before the env's library
//! (Windows: bin/x64 before PATH; macOS: the rpath before the fallback
//! path): after a `pixi update` it would be the env's old one. A
//! privately named copy (linux, `libcurl.rz.4`) is recognised by its
//! original name (`envFileName`). A library
//! the env no longer has at all (a soname bump) is not recognised and
//! stays; nothing needs it, and removing the tree drops it.
//!
//! copy, after the bootstrap: every binary in the tree, then every copy,
//! until no copy is added, by the libraries each names (`needed`, read
//! here: DT_NEEDED; LC_LOAD_DYLIB, LC_LOAD_WEAK_DYLIB, LC_REEXPORT_DYLIB,
//! LC_LOAD_UPWARD_DYLIB and LC_LAZY_LOAD_DYLIB; the import and delay-import
//! tables):
//! - linux: each name the env's lib/ has, copied (links followed) into
//!   <prefix>/lib, user-writable, then `<strip> --strip-debug` (the env's
//!   binutils: conda-forge's libraries ship with full DWARF, libstdc++.so.6
//!   24 MiB against about 2 without, and R's own binaries are built
//!   stripped; zig 0.17.1's objcopy has no --strip-debug for them).
//!   R's binaries find the copies through the relative rpaths build.zig
//!   writes, the copies each other through conda-forge's $ORIGIN.
//!   Then private names (`privatize`): the copies only R's internet
//!   module needs (the closure of lib/R/modules/internet.so minus the
//!   closure of every other binary of the tree: libcurl, OpenSSL, libssh2,
//!   nghttp2, libpsl, krb5 and its helpers today), and libfontconfig, are
//!   renamed `.so.` -> `.rz.` (libcurl.so.4 -> libcurl.rz.4), and every
//!   ELF file of the tree is rewritten to name them so (`elfRename`:
//!   DT_NEEDED, DT_SONAME, Verneed's vn_file and the base Verdef name,
//!   with its vd_hash; same length, in place). A
//!   package linked to the system's libcurl.so.4 (or libssl.so.3,
//!   libfontconfig.so.1) then binds the system's even after R loaded
//!   its own, and R's module still binds the tree's after a package
//!   loaded the system's: the vendored copies carry the build env's
//!   CA file and OPENSSLDIR compiled in, and on OpenSSL 3.0 systems the
//!   tree's libcurl cannot use the system's libssl.so.3 (b15-release F77,
//!   F80, R-D62, R-D63). R's own modules configure their copies
//!   themselves (patch 0011's CA rule; the cairo module's fontconfig
//!   configuration, patch 0020), nothing is exported to the environment.
//! - macOS: `@rpath/<name>` and `<env>/lib/<name>` names the env's lib/
//!   has, copied the same way, without strip. A copy that names another
//!   library by the env's absolute path (conda-forge's libncurses
//!   re-exports libtinfo so; the full variant had it until build 19)
//!   gets `@loader_path/<name>` instead, by
//!   /usr/bin/install_name_tool, then an ad hoc signature by
//!   /usr/bin/codesign (the change voids the old one): the stated macOS
//!   exception, as build.zig's xcrun (b15 D3 a).
//! - Windows: every PE file in the tree (R's own, rzig's in bin/toolchain,
//!   and the Tcl DLLs in R_HOME/Tcl/bin: tcl86t.dll needs zlib1.dll), and
//!   with --omp libomp.dll (packages get OpenMP: build.zig's
//!   targetFeatures, openmp_pkgs), each DLL the env's Library/bin has
//!   copied into
//!   R_HOME/bin/x64, where the loader looks first. The Tcl DLLs stay only
//!   in Tcl/bin, CRAN's layout: a copy in bin/x64 wins the search order
//!   but then looks for init.tcl relative to itself and fails.
//!
//! lapack-names (b16 T3, menu 13 a): the external SUBROUTINE and FUNCTION
//! names of Rlapack's Fortran (lowercase with flang's trailing `_`; module
//! procedures are not external), sorted, as zigbuild/rspec.zig's
//! rlapack_names, the names Rlapack exports (build.zig, exportList). With
//! --expect, build.zig's check before Rlapack links: exit 1 unless the
//! list file (one name per line) holds exactly these names.
//!
//! Both are no-ops when the prefix is the env (the conda build, whose
//! packages provide the libraries): build.zig does not run them then.
//!
//! omp, the conda build on aarch64 Windows only (W19-OMP b): libomp.dll
//! from the env's Library/bin into R_HOME/bin, beside R.dll, which
//! imports it. R.exe there is CRAN's launcher, which adds nothing to PATH,
//! so R would not start from an env that is not activated
//! (0xC0000135). win-64's conda build needs no copy: its bin/R.exe (Rfe)
//! puts Library/bin on PATH. The copy is the llvm-openmp build the
//! package pins exactly, and Windows loads one DLL per name per process,
//! so the process still has one OpenMP runtime.
//! --os names the tree's OS (default this machine's), so a tree of
//! another OS can be checked here. --r-arch names Windows' R_ARCH without
//! its slash: x64 (the default) or none (aarch64).
const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;
const Dir = Io.Dir;
const mem = std.mem;

pub const Os = enum { linux, macos, windows };

const usage =
    \\usage: vendor remove <prefix> <env> [--os linux|macos|windows] [--r-arch x64|none]
    \\       vendor copy <prefix> <env> [--os linux|macos|windows] [--r-arch x64|none] [--omp] [--strip <strip>]
    \\       vendor omp <prefix> <env> [--os windows] [--r-arch x64|none]
    \\       vendor lapack-names [--expect <list>] <fortran file>...
    \\
;

pub fn main(init: std.process.Init) !u8 {
    const arena = init.arena.allocator();
    const io = init.io;
    const args = try init.minimal.args.toSlice(arena);
    if (args.len >= 2 and mem.eql(u8, args[1], "lapack-names")) return lapackNamesMain(arena, io, args[2..]);
    if (args.len < 4) {
        std.debug.print("{s}", .{usage});
        return 2;
    }
    var o: Options = .{ .prefix = args[2], .env = args[3] };
    var i: usize = 4;
    while (i < args.len) : (i += 1) {
        const a = args[i];
        if (mem.eql(u8, a, "--omp")) {
            o.omp = true;
        } else if ((mem.eql(u8, a, "--os") or mem.eql(u8, a, "--strip") or mem.eql(u8, a, "--r-arch")) and i + 1 < args.len) {
            i += 1;
            if (mem.eql(u8, a, "--strip")) {
                o.strip = args[i];
            } else if (mem.eql(u8, a, "--r-arch")) {
                o.r_arch = if (mem.eql(u8, args[i], "none")) "" else args[i];
            } else o.os = std.meta.stringToEnum(Os, args[i]) orelse {
                std.debug.print("{s}", .{usage});
                return 2;
            };
        } else {
            std.debug.print("{s}", .{usage});
            return 2;
        }
    }
    if (mem.eql(u8, args[1], "remove")) {
        const n = try remove(arena, io, o);
        if (n > 0) std.debug.print("== removed {d} libraries an earlier build vendored\n", .{n});
        return 0;
    }
    if (mem.eql(u8, args[1], "copy")) {
        const copied = copy(arena, io, o) catch |err| {
            std.debug.print("error: vendor copy: {t}\n", .{err});
            return 1;
        };
        std.debug.print("== vendored {d} {s} into {s}\n", .{ copied.len, if (o.os == .windows) "conda DLLs" else "conda libraries", try destDir(arena, o) });
        return 0;
    }
    if (mem.eql(u8, args[1], "omp")) {
        const to = copyOmp(arena, io, o) catch |err| {
            std.debug.print("error: vendor omp: {t}\n", .{err});
            return 1;
        };
        std.debug.print("== copied libomp.dll to {s}\n", .{to});
        return 0;
    }
    std.debug.print("{s}", .{usage});
    return 2;
}

pub const Options = struct {
    prefix: []const u8,
    env: []const u8,
    os: Os = switch (builtin.os.tag) {
        .linux => .linux,
        .macos => .macos,
        .windows => .windows,
        else => .linux,
    },
    omp: bool = false,
    /// Windows: R_ARCH without its slash, "x64" on x86_64, "" on aarch64
    r_arch: []const u8 = "x64",
    /// linux: the program run as `<strip> --strip-debug <copy>`; null: none
    strip: ?[]const u8 = null,
};

/// Where the copies go: <prefix>/lib (unix), R_HOME/bin$(R_ARCH)
/// (Windows: bin/x64 on x86_64, bin on aarch64).
fn destDir(arena: mem.Allocator, o: Options) ![]const u8 {
    return if (o.os == .windows)
        std.fmt.allocPrint(arena, "{s}/Library/lib/R/bin{s}{s}", .{ o.prefix, if (o.r_arch.len > 0) "/" else "", o.r_arch })
    else
        std.fmt.allocPrint(arena, "{s}/lib", .{o.prefix});
}

/// Where they come from: <env>/lib (unix), <env>/Library/bin (Windows).
fn envDir(arena: mem.Allocator, o: Options) ![]const u8 {
    return if (o.os == .windows)
        std.fmt.allocPrint(arena, "{s}/Library/bin", .{o.env})
    else
        std.fmt.allocPrint(arena, "{s}/lib", .{o.env});
}

fn exists(io: Io, path: []const u8) bool {
    Dir.cwd().access(io, path, .{}) catch return false;
    return true;
}

/// A file, or a link to one, at `path` (`[ -f ]`).
fn isFile(io: Io, path: []const u8) bool {
    const st = Dir.cwd().statFile(io, path, .{}) catch return false;
    return st.kind == .file;
}

/// The files an earlier copy left in the tree, by name (see the header).
pub fn vendored(arena: mem.Allocator, io: Io, o: Options) ![]const []const u8 {
    const dest = try destDir(arena, o);
    const env = try envDir(arena, o);
    var out: std.ArrayList([]const u8) = .empty;
    var dir = Dir.cwd().openDir(io, dest, .{ .iterate = true }) catch |err| switch (err) {
        error.FileNotFound => return out.items,
        else => |e| return e,
    };
    defer dir.close(io);
    var it = dir.iterate();
    while (try it.next(io)) |e| {
        // as a shell glob: no dot files; a directory, or a link to one, is not a file
        if (e.name[0] == '.' or e.kind == .directory) continue;
        if (e.kind == .sym_link) {
            const st = dir.statFile(io, e.name, .{}) catch null;
            if (st != null and st.?.kind == .directory) continue;
        }
        if (o.os == .windows and !mem.endsWith(u8, e.name, ".dll")) continue;
        const env_name = if (o.os == .linux) try envFileName(arena, e.name) else e.name;
        const in_env = try std.fmt.allocPrint(arena, "{s}/{s}", .{ env, env_name });
        // unix: a file or a link there (even a dangling one), as `[ -e ] || [ -L ]`
        const there = if (o.os == .windows) isFile(io, in_env) else blk: {
            if (exists(io, in_env)) break :blk true;
            _ = Dir.cwd().statFile(io, in_env, .{ .follow_symlinks = false }) catch break :blk false;
            break :blk true;
        };
        if (there) try out.append(arena, try std.fmt.allocPrint(arena, "{s}/{s}", .{ dest, e.name }));
    }
    mem.sort([]const u8, out.items, {}, lessThan);
    return out.items;
}

fn lessThan(_: void, a: []const u8, b: []const u8) bool {
    return mem.lessThan(u8, a, b);
}

/// A library's private name (linux, `privatize`): its first `.so.`, or a
/// final `.so`, as `.rz.`/`.rz` (libcurl.so.4 -> libcurl.rz.4): the same
/// length, so `elfRename` rewrites the names in place, and no `.so`, so
/// no link (-lcurl, -l:libssl.so.3) can find the copy. null: no `.so`.
pub fn privateName(arena: mem.Allocator, name: []const u8) !?[]const u8 {
    return swapSuffix(arena, name, ".so", ".rz");
}

/// The env's name of a copy in the tree: `privateName` undone
/// (libcurl.rz.4 -> libcurl.so.4); any other name as it is.
pub fn envFileName(arena: mem.Allocator, name: []const u8) ![]const u8 {
    return (try swapSuffix(arena, name, ".rz", ".so")) orelse name;
}

fn swapSuffix(arena: mem.Allocator, name: []const u8, from: []const u8, to: []const u8) !?[]const u8 {
    const at = blk: {
        var i: usize = 0;
        while (mem.indexOfPos(u8, name, i, from)) |k| : (i = k + 1) {
            if (k + from.len == name.len or name[k + from.len] == '.') break :blk k;
        }
        return null;
    };
    const out = try arena.dupe(u8, name);
    @memcpy(out[at..][0..to.len], to);
    return out;
}

/// Removes what `vendored` finds; how many.
pub fn remove(arena: mem.Allocator, io: Io, o: Options) !usize {
    const files = try vendored(arena, io, o);
    for (files) |f| try Dir.cwd().deleteFile(io, f);
    return files.len;
}

/// `omp` (see the header): libomp.dll into R_HOME/bin$(R_ARCH),
/// replacing a copy an earlier run made; the copy's path. An env without
/// libomp.dll is an error: build.zig runs this only where R.dll imports it.
pub fn copyOmp(arena: mem.Allocator, io: Io, o: Options) ![]const u8 {
    if (o.os != .windows) return error.NotWindows;
    const from = try std.fmt.allocPrint(arena, "{s}/libomp.dll", .{try envDir(arena, o)});
    if (!isFile(io, from)) {
        std.debug.print("error: {s} not found\n", .{from});
        return error.NoLibomp;
    }
    const dest = try destDir(arena, o);
    try Dir.cwd().createDirPath(io, dest);
    const to = try std.fmt.allocPrint(arena, "{s}/libomp.dll", .{dest});
    try copyOne(io, from, to, o);
    return to;
}

/// Copies the closure (see the header); the copies' paths, in order.
pub fn copy(arena: mem.Allocator, io: Io, o: Options) ![]const []const u8 {
    const cwd = Dir.cwd();
    const dest = try destDir(arena, o);
    const env = try envDir(arena, o);
    try cwd.createDirPath(io, dest);
    var bins: std.ArrayList([]const u8) = .empty;
    var copied: std.ArrayList([]const u8) = .empty;
    // the tree's binaries: Windows every .dll and .exe under the prefix;
    // unix every ELF or Mach-O file under <prefix>/lib (by magic: rzig in
    // bin/toolchain counts too)
    const root = if (o.os == .windows) o.prefix else dest;
    {
        var dir = try cwd.openDir(io, root, .{ .iterate = true });
        defer dir.close(io);
        var w = try dir.walk(arena);
        defer w.deinit();
        while (try w.next(io)) |e| {
            if (e.kind != .file) continue;
            const path = try std.fmt.allocPrint(arena, "{s}/{s}", .{ root, e.path });
            if (o.os == .windows) {
                if (mem.endsWith(u8, e.basename, ".dll") or mem.endsWith(u8, e.basename, ".exe"))
                    try bins.append(arena, path);
            } else if (try isBinary(io, path, o.os)) try bins.append(arena, path);
        }
    }
    mem.sort([]const u8, bins.items, {}, lessThan);
    if (o.os == .windows and o.omp) {
        const omp = try std.fmt.allocPrint(arena, "{s}/libomp.dll", .{dest});
        if (!exists(io, omp)) {
            try copyOne(io, try std.fmt.allocPrint(arena, "{s}/libomp.dll", .{env}), omp, o);
            try bins.append(arena, omp);
            try copied.append(arena, omp);
        }
    }
    // linux: each binary's names, for `privatize`
    var deps: std.ArrayList([]const []const u8) = .empty;
    var i: usize = 0;
    while (i < bins.items.len) : (i += 1) {
        const f = bins.items[i];
        const names = try neededOf(arena, io, f);
        try deps.append(arena, names);
        for (names) |n| {
            // linux: a name `privatize` gave an earlier copy (a binary not
            // reinstalled since) stands for the env's
            const name = if (o.os == .linux) try envFileName(arena, n) else envName(n, o) orelse continue;
            if (o.os == .windows and (std.ascii.eqlIgnoreCase(name, "tcl86t.dll") or std.ascii.eqlIgnoreCase(name, "tk86t.dll"))) continue;
            const from = try std.fmt.allocPrint(arena, "{s}/{s}", .{ env, name });
            if (!isFile(io, from)) continue;
            const to = try std.fmt.allocPrint(arena, "{s}/{s}", .{ dest, std.fs.path.basenamePosix(name) });
            if (exists(io, to) or isLink(io, to)) continue;
            if (o.os == .linux) {
                if (try privateName(arena, std.fs.path.basenamePosix(name))) |p|
                    if (exists(io, try std.fmt.allocPrint(arena, "{s}/{s}", .{ dest, p }))) continue;
            }
            try copyOne(io, from, to, o);
            try bins.append(arena, to);
            try copied.append(arena, to);
        }
    }
    if (o.os == .linux) try privatize(arena, io, o, dest, bins.items, deps.items);
    if (o.os == .macos) try loaderPaths(arena, io, o, dest);
    return copied.items;
}

/// Whether `f` is lib/R/modules/internet.so. Its directories may be
/// separated by `\` too: a walk on a Windows host, as vendor.zig's tests
/// run there, gives them so (b15-release F81).
fn isInternetModule(f: []const u8) bool {
    const want = "/lib/R/modules/internet.so";
    if (f.len < want.len) return false;
    for (f[f.len - want.len ..], want) |c, w| {
        if (c == w) continue;
        if (w == '/' and c == '\\') continue;
        return false;
    }
    return true;
}

/// Libraries that get a private name wherever the tree has them, beside
/// the internet module's own closure: fontconfig, which R's cairo module
/// configures itself (patch 0020; b15-release R-D63).
const always_private = [_][]const u8{"libfontconfig.so."};

/// linux, after the copies (see the header): which copies get a private
/// name, computed from `deps` (each of `bins`' names, in order): the
/// copies lib/R/modules/internet.so reaches, minus those any other binary
/// of the tree reaches (R's own, rzig, the other copies through them),
/// plus `always_private`'s. Each is renamed in `dest` (over an earlier
/// copy of that name), then every ELF file of `bins` names it so
/// (`elfRename`), written back only when it changed. Idempotent: a tree
/// already renamed reaches the same copies through `envFileName`. A copy
/// is never renamed back: when the set changes, a copy no longer private
/// keeps its `.rz.` name, so a `copy` run by hand starts with `remove`
/// (build.zig's vendor step always does).
fn privatize(arena: mem.Allocator, io: Io, o: Options, dest: []const u8, bins: [][]const u8, deps: []const []const []const u8) !void {
    const env = try envDir(arena, o);
    // the copies in `dest`, by their env name
    var copy_of: std.StringHashMapUnmanaged(usize) = .empty;
    for (bins, 0..) |f, k| {
        const dir = std.fs.path.dirnamePosix(f) orelse continue;
        if (!mem.eql(u8, dir, dest)) continue;
        const name = try envFileName(arena, std.fs.path.basenamePosix(f));
        if (!exists(io, try std.fmt.allocPrint(arena, "{s}/{s}", .{ env, name }))) continue;
        try copy_of.put(arena, name, k);
    }
    const reach = struct {
        fn walk(a: mem.Allocator, from: usize, d: []const []const []const u8, c: *const std.StringHashMapUnmanaged(usize), seen: []bool) !void {
            var stack: std.ArrayList(usize) = .empty;
            try stack.append(a, from);
            while (stack.pop()) |k| {
                for (d[k]) |n| {
                    const j = c.get(try envFileName(a, n)) orelse continue;
                    if (seen[j]) continue;
                    seen[j] = true;
                    try stack.append(a, j);
                }
            }
        }
    }.walk;
    const by_module = try arena.alloc(bool, bins.len);
    const by_others = try arena.alloc(bool, bins.len);
    @memset(by_module, false);
    @memset(by_others, false);
    const is_copy = try arena.alloc(bool, bins.len);
    @memset(is_copy, false);
    var it = copy_of.valueIterator();
    while (it.next()) |k| is_copy[k.*] = true;
    for (bins, 0..) |f, k| {
        if (is_copy[k]) continue;
        if (isInternetModule(f))
            try reach(arena, k, deps, &copy_of, by_module)
        else
            try reach(arena, k, deps, &copy_of, by_others);
    }
    // old (env) name -> private name
    var map: std.ArrayList([2][]const u8) = .empty;
    var cit = copy_of.iterator();
    while (cit.next()) |e| {
        const k = e.value_ptr.*;
        const name = e.key_ptr.*;
        const always = for (always_private) |p| {
            if (mem.startsWith(u8, name, p)) break true;
        } else false;
        if (!always and !(by_module[k] and !by_others[k])) continue;
        const priv = try privateName(arena, name) orelse continue;
        try map.append(arena, .{ name, priv });
        const to = try std.fmt.allocPrint(arena, "{s}/{s}", .{ dest, priv });
        if (!mem.eql(u8, bins[k], to)) {
            try Dir.cwd().rename(bins[k], Dir.cwd(), to, io);
            bins[k] = to;
        }
    }
    if (map.items.len == 0) return;
    mem.sort([2][]const u8, map.items, {}, struct {
        fn lt(_: void, a: [2][]const u8, b: [2][]const u8) bool {
            return mem.lessThan(u8, a[0], b[0]);
        }
    }.lt);
    var n_files: usize = 0;
    var n_names: usize = 0;
    for (bins) |f| {
        const gpa = std.heap.page_allocator;
        const bytes = try Dir.cwd().readFileAlloc(io, f, gpa, .limited(1 << 31));
        defer gpa.free(bytes);
        var scratch: std.heap.ArenaAllocator = .init(gpa);
        defer scratch.deinit();
        const n = elfRename(scratch.allocator(), bytes, map.items) catch |err| {
            std.debug.print("error: {s}: cannot give its libraries their private names: {t}\n", .{ f, err });
            return err;
        };
        if (n == 0) continue;
        try writeOver(io, f, bytes);
        n_files += 1;
        n_names += n;
    }
    var names: std.ArrayList([]const u8) = .empty;
    for (map.items) |m| try names.append(arena, m[1]);
    std.debug.print("== private names (b15-release F77, F80): {s}; {d} names rewritten in {d} files\n", .{ try mem.join(arena, " ", names.items), n_names, n_files });
}

/// `bytes` as the file at `path`, through a new file renamed over it
/// (a hard link to the file, e.g. in a cache, keeps the old bytes), with
/// the old file's permissions.
fn writeOver(io: Io, path: []const u8, bytes: []const u8) !void {
    const cwd = Dir.cwd();
    const st = try cwd.statFile(io, path, .{});
    var buf: [4096]u8 = undefined;
    const tmp = try std.fmt.bufPrint(&buf, "{s}.rz-tmp", .{path});
    try cwd.writeFile(io, .{ .sub_path = tmp, .data = bytes, .flags = .{ .permissions = st.permissions } });
    try cwd.rename(tmp, cwd, path, io);
}

/// `needed` of the file at `path`, the names copied into `arena`: the
/// file's bytes are freed again (the closure reads every binary of the
/// tree and every copy, some tens of MB each).
fn neededOf(arena: mem.Allocator, io: Io, path: []const u8) ![]const []const u8 {
    const gpa = std.heap.page_allocator;
    const bytes = Dir.cwd().readFileAlloc(io, path, gpa, .limited(1 << 31)) catch |err| {
        std.debug.print("error: cannot read {s}: {t}\n", .{ path, err });
        return err;
    };
    defer gpa.free(bytes);
    var scratch: std.heap.ArenaAllocator = .init(gpa);
    defer scratch.deinit();
    const names = needed(scratch.allocator(), bytes) catch |err| {
        std.debug.print("error: {s}: cannot read its libraries: {t}\n", .{ path, err });
        return err;
    };
    const out = try arena.alloc([]const u8, names.len);
    for (names, out) |n, *o| o.* = try arena.dupe(u8, n);
    return out;
}

fn isLink(io: Io, path: []const u8) bool {
    const st = Dir.cwd().statFile(io, path, .{ .follow_symlinks = false }) catch return false;
    return st.kind == .sym_link;
}

/// The env-relative name a library reference stands for: the name itself
/// on linux and Windows; on macOS `@rpath/<name>` or `<env>/lib/<name>`,
/// else null (the system's, @loader_path/...).
fn envName(ref: []const u8, o: Options) ?[]const u8 {
    if (o.os != .macos) return ref;
    if (mem.startsWith(u8, ref, "@rpath/")) return ref["@rpath/".len..];
    if (mem.startsWith(u8, ref, o.env) and mem.startsWith(u8, ref[o.env.len..], "/lib/")) return ref[o.env.len + "/lib/".len ..];
    return null;
}

/// `from` (links followed) to `to`, user-writable; linux: --strip-debug.
fn copyOne(io: Io, from: []const u8, to: []const u8, o: Options) !void {
    const cwd = Dir.cwd();
    const st = try cwd.statFile(io, from, .{});
    // u+w; Windows: the env's attributes (zig 0.17.1's setReadOnly does
    // not compile there, and conda's DLLs are not read-only)
    const perm: Io.File.Permissions = if (builtin.os.tag == .windows) st.permissions else .fromMode(st.permissions.toMode() | 0o200);
    cwd.copyFile(from, cwd, to, io, .{ .permissions = perm }) catch |err| {
        std.debug.print("error: cannot copy {s} to {s}: {t}\n", .{ from, to, err });
        return err;
    };
    if (o.os == .linux) if (o.strip) |strip| try runChecked(io, &.{ strip, "--strip-debug", to });
}

fn runChecked(io: Io, argv: []const []const u8) !void {
    var child = std.process.spawn(io, .{ .argv = argv }) catch |err| {
        std.debug.print("error: cannot run {s}: {t}\n", .{ argv[0], err });
        return err;
    };
    const term = try child.wait(io);
    if (!term.success()) {
        std.debug.print("error: {s} failed on {s}\n", .{ argv[0], argv[argv.len - 1] });
        return error.CommandFailed;
    }
}

/// macOS: each dylib directly in `dest` whose load commands name a library
/// by the env's absolute path: each such name becomes
/// `@loader_path/<name>`, then the dylib is signed ad hoc again.
fn loaderPaths(arena: mem.Allocator, io: Io, o: Options, dest: []const u8) !void {
    var dir = try Dir.cwd().openDir(io, dest, .{ .iterate = true });
    defer dir.close(io);
    var names: std.ArrayList([]const u8) = .empty;
    var it = dir.iterate();
    while (try it.next(io)) |e| {
        if (e.kind == .directory or !mem.endsWith(u8, e.name, ".dylib")) continue;
        try names.append(arena, try arena.dupe(u8, e.name));
    }
    mem.sort([]const u8, names.items, {}, lessThan);
    const abs = try std.fmt.allocPrint(arena, "{s}/lib/", .{o.env});
    for (names.items) |n| {
        const f = try std.fmt.allocPrint(arena, "{s}/{s}", .{ dest, n });
        const refs = try neededOf(arena, io, f);
        var changed: std.ArrayList([]const u8) = .empty;
        for (refs) |r| {
            if (!mem.startsWith(u8, r, abs)) continue;
            try runChecked(io, &.{ "/usr/bin/install_name_tool", "-change", r, try std.fmt.allocPrint(arena, "@loader_path/{s}", .{std.fs.path.basename(r)}), f });
            try changed.append(arena, r);
        }
        if (changed.items.len == 0) continue;
        try runChecked(io, &.{ "/usr/bin/codesign", "--force", "--sign", "-", f });
        std.debug.print("== {s}: env paths now @loader_path ({s})\n", .{ n, try mem.join(arena, ",", changed.items) });
    }
}

// ---------------------------------------------------------------------------
// The readers

pub const Format = enum { elf, macho, fat, pe };

/// By magic: ELF; a thin 64-bit little-endian Mach-O; a universal (fat)
/// Mach-O (a Java class file shares its magic: there the next word, the
/// class file version, is 45 or more, never a count of slices); a PE image.
pub fn format(bytes: []const u8) ?Format {
    if (bytes.len >= 4 and mem.eql(u8, bytes[0..4], "\x7fELF")) return .elf;
    if (bytes.len >= 4 and mem.eql(u8, bytes[0..4], "\xcf\xfa\xed\xfe")) return .macho;
    if (bytes.len >= 8 and (mem.eql(u8, bytes[0..4], "\xca\xfe\xba\xbe") or mem.eql(u8, bytes[0..4], "\xca\xfe\xba\xbf"))) {
        const n = mem.readInt(u32, bytes[4..8], .big);
        if (n > 0 and n < 16) return .fat;
    }
    if (bytes.len >= 0x40 and mem.eql(u8, bytes[0..2], "MZ")) {
        const off = mem.readInt(u32, bytes[0x3c..][0..4], .little);
        if (off + 4 <= bytes.len and mem.eql(u8, bytes[off..][0..4], "PE\x00\x00")) return .pe;
    }
    return null;
}

/// A binary of `os`'s kind, by its first eight bytes: ELF on linux, a
/// thin 64-bit or a universal Mach-O on macOS.
fn isBinary(io: Io, path: []const u8, os: Os) !bool {
    var f = Dir.cwd().openFile(io, path, .{}) catch return false;
    defer f.close(io);
    var buf: [8]u8 = undefined;
    var r = f.reader(io, &.{});
    r.interface.readSliceAll(&buf) catch return false;
    const got = format(&buf) orelse return false;
    return if (os == .macos) got == .macho or got == .fat else got == .elf;
}

pub const Error = error{ Truncated, Unsupported, OutOfMemory };

/// The libraries `bytes` names, in order: ELF's DT_NEEDED; Mach-O's
/// dependent dylibs (load, weak, re-export, upward, lazy; not its own
/// LC_ID_DYLIB); PE's import and delay-import DLL names. Not a binary:
/// error.Unsupported.
pub fn needed(arena: mem.Allocator, bytes: []const u8) Error![]const []const u8 {
    return switch (format(bytes) orelse return error.Unsupported) {
        .elf => elfNeeded(arena, bytes),
        .macho => machoNeeded(arena, bytes),
        .fat => fatNeeded(arena, bytes),
        .pe => peNeeded(arena, bytes),
    };
}

pub fn int(comptime T: type, bytes: []const u8, off: u64) Error!T {
    if (off + @sizeOf(T) > bytes.len) return error.Truncated;
    return mem.readInt(T, bytes[@intCast(off)..][0..@sizeOf(T)], .little);
}

pub fn cstr(bytes: []const u8, off: u64) Error![]const u8 {
    if (off >= bytes.len) return error.Truncated;
    const s = bytes[@intCast(off)..];
    return s[0 .. mem.indexOfScalar(u8, s, 0) orelse return error.Truncated];
}

/// ELF64, little-endian (every R platform's): PT_DYNAMIC's DT_NEEDED
/// entries, in DT_STRTAB, whose address a PT_LOAD segment maps.
fn elfNeeded(arena: mem.Allocator, b: []const u8) Error![]const []const u8 {
    if (b.len < 64 or b[4] != 2 or b[5] != 1) return error.Unsupported;
    const phoff = try int(u64, b, 0x20);
    const phentsize = try int(u16, b, 0x36);
    const phnum = try int(u16, b, 0x38);
    var dyn_off: ?u64 = null;
    var dyn_size: u64 = 0;
    var k: u64 = 0;
    while (k < phnum) : (k += 1) {
        const ph = phoff + k * phentsize;
        if (try int(u32, b, ph) == 2) { // PT_DYNAMIC
            dyn_off = try int(u64, b, ph + 8);
            dyn_size = try int(u64, b, ph + 32);
        }
    }
    const doff = dyn_off orelse return &.{};
    var strtab: ?u64 = null;
    var offs: std.ArrayList(u64) = .empty;
    var e: u64 = 0;
    while (e + 16 <= dyn_size) : (e += 16) {
        const tag = try int(i64, b, doff + e);
        const val = try int(u64, b, doff + e + 8);
        switch (tag) {
            0 => break, // DT_NULL
            1 => try offs.append(arena, val), // DT_NEEDED
            5 => strtab = val, // DT_STRTAB (an address)
            else => {},
        }
    }
    if (offs.items.len == 0) return &.{};
    const str_off = try elfFileOff(b, strtab orelse return error.Truncated);
    var out: std.ArrayList([]const u8) = .empty;
    for (offs.items) |o| try out.append(arena, try cstr(b, str_off + o));
    return out.items;
}

/// The file offset of ELF address `addr`: through the PT_LOAD that maps it.
pub fn elfFileOff(b: []const u8, addr: u64) Error!u64 {
    const phoff = try int(u64, b, 0x20);
    const phentsize = try int(u16, b, 0x36);
    const phnum = try int(u16, b, 0x38);
    var k: u64 = 0;
    while (k < phnum) : (k += 1) {
        const ph = phoff + k * phentsize;
        if (try int(u32, b, ph) != 1) continue; // PT_LOAD
        const p_offset = try int(u64, b, ph + 8);
        const p_vaddr = try int(u64, b, ph + 16);
        const p_filesz = try int(u64, b, ph + 32);
        if (addr >= p_vaddr and addr < p_vaddr + p_filesz) return addr - p_vaddr + p_offset;
    }
    return error.Truncated;
}

pub const RenameError = Error || error{TailMerged};

/// ELF64, little-endian: each library name the file's DT_NEEDED,
/// DT_SONAME and Verneed vn_file entries, and its base version
/// definition (VER_FLG_BASE: the library's own name, as DT_SONAME), hold
/// that is a first column of `map` is overwritten in DT_STRTAB with its
/// second column, a name of the same length (`privateName`); how many
/// entries were. glibc's loader matches DT_NEEDED and vn_file against the
/// sonames of loaded objects, so a vn_file left with the old name fails at
/// load ("version ... not found"); it skips the base definition, whose
/// vd_hash is set to the new name's ELF hash all the same. Version names
/// (OPENSSL_3.0.0) are not names of libraries and stay, so no vna_hash
/// changes. Refused, with nothing
/// changed (error.TailMerged), when any other reference into the string
/// table points inside one of those names: another such entry,
/// DT_RPATH/DT_RUNPATH, DT_AUXILIARY/DT_FILTER, a Vernaux or Verdaux name,
/// or a .dynsym symbol's name (a linker may store "curl.so.4" as the
/// tail of "libcurl.so.4", and the rewrite would change both), or when
/// such a reference names a longer string whose tail is one of those
/// names (a name stored as the tail of "xlibcurl.so.4"). The
/// symbols are found through the section headers: a file without them
/// whose names would change is refused too (error.Unsupported). Running it
/// again changes nothing. b15-release F77, F80; R-D63.
pub fn elfRename(arena: mem.Allocator, b: []u8, map: []const [2][]const u8) RenameError!usize {
    if (b.len < 64 or b[4] != 2 or b[5] != 1) return error.Unsupported;
    const phoff = try int(u64, b, 0x20);
    const phentsize = try int(u16, b, 0x36);
    const phnum = try int(u16, b, 0x38);
    var dyn_off: ?u64 = null;
    var dyn_size: u64 = 0;
    var k: u64 = 0;
    while (k < phnum) : (k += 1) {
        const ph = phoff + k * phentsize;
        if (try int(u32, b, ph) == 2) { // PT_DYNAMIC
            dyn_off = try int(u64, b, ph + 8);
            dyn_size = try int(u64, b, ph + 32);
        }
    }
    const doff = dyn_off orelse return 0;
    // string table offsets: the library names this may rewrite, and
    // every other reference
    var names: std.ArrayList(u64) = .empty;
    var others: std.ArrayList(u64) = .empty;
    var strtab: ?u64 = null;
    var strsz: u64 = 0;
    var verneed: ?u64 = null;
    var verneednum: u64 = 0;
    var verdef: ?u64 = null;
    var verdefnum: u64 = 0;
    var e: u64 = 0;
    while (e + 16 <= dyn_size) : (e += 16) {
        const tag = try int(i64, b, doff + e);
        const val = try int(u64, b, doff + e + 8);
        switch (tag) {
            0 => break, // DT_NULL
            1, 14 => try names.append(arena, val), // DT_NEEDED, DT_SONAME
            15, 29, 0x7ffffffd, 0x7fffffff => try others.append(arena, val), // DT_RPATH, DT_RUNPATH, DT_AUXILIARY, DT_FILTER
            5 => strtab = val, // DT_STRTAB (an address)
            10 => strsz = val, // DT_STRSZ
            0x6ffffffe => verneed = val, // DT_VERNEED
            0x6fffffff => verneednum = val, // DT_VERNEEDNUM
            0x6ffffffc => verdef = val, // DT_VERDEF
            0x6ffffffd => verdefnum = val, // DT_VERDEFNUM
            else => {},
        }
    }
    const str_off = try elfFileOff(b, strtab orelse return 0);
    // Elf64_Verneed (16 bytes: vn_cnt at 2, vn_file 4, vn_aux 8, vn_next
    // 12), each with vn_cnt Elf64_Vernaux (16: vna_name at 8, vna_next 12)
    if (verneed) |addr| {
        var off = try elfFileOff(b, addr);
        var i: u64 = 0;
        while (i < verneednum) : (i += 1) {
            try names.append(arena, try int(u32, b, off + 4));
            var aux = off + try int(u32, b, off + 8);
            var j: u64 = 0;
            const cnt = try int(u16, b, off + 2);
            while (j < cnt) : (j += 1) {
                try others.append(arena, try int(u32, b, aux + 8));
                aux += try int(u32, b, aux + 12);
            }
            const next = try int(u32, b, off + 12);
            if (next == 0) break;
            off += next;
        }
    }
    // Elf64_Verdef (20 bytes: vd_flags at 2, vd_cnt 6, vd_hash 8, vd_aux
    // 12, vd_next 16), each with vd_cnt Elf64_Verdaux (8: vda_name at 0,
    // vda_next 4); the base definition's first name is the library's own
    // (the file offset of its vd_hash, by the name's string offset)
    var base_hash: std.ArrayList(struct { u64, u64 }) = .empty;
    if (verdef) |addr| {
        var off = try elfFileOff(b, addr);
        var i: u64 = 0;
        while (i < verdefnum) : (i += 1) {
            var aux = off + try int(u32, b, off + 12);
            var j: u64 = 0;
            const cnt = try int(u16, b, off + 6);
            const base = try int(u16, b, off + 2) & 1 != 0; // VER_FLG_BASE
            while (j < cnt) : (j += 1) {
                const name = try int(u32, b, aux);
                if (base and j == 0) {
                    try names.append(arena, name);
                    try base_hash.append(arena, .{ name, off + 8 });
                } else try others.append(arena, name);
                aux += try int(u32, b, aux + 4);
            }
            const next = try int(u32, b, off + 16);
            if (next == 0) break;
            off += next;
        }
    }
    // the entries to rewrite: (offset, new name)
    var todo: std.ArrayList(struct { u64, []const u8 }) = .empty;
    for (names.items) |o| {
        const s = try cstr(b, str_off + o);
        for (map) |m| {
            if (!mem.eql(u8, s, m[0])) continue;
            if (m[1].len != s.len) return error.Unsupported;
            if (o + s.len >= strsz) return error.Truncated;
            try todo.append(arena, .{ o, m[1] });
            break;
        }
    }
    if (todo.items.len == 0) return 0;
    // .dynsym's names (SHT_DYNSYM: sh_offset at 24, sh_size 32,
    // sh_entsize 56; st_name at 0 of each symbol)
    const shoff = try int(u64, b, 0x28);
    const shentsize = try int(u16, b, 0x3a);
    const shnum = try int(u16, b, 0x3c);
    if (shoff == 0 or shnum == 0) return error.Unsupported;
    k = 0;
    while (k < shnum) : (k += 1) {
        const sh = shoff + k * shentsize;
        if (try int(u32, b, sh + 4) != 11) continue;
        const off = try int(u64, b, sh + 24);
        const size = try int(u64, b, sh + 32);
        const ent = try int(u64, b, sh + 56);
        if (ent == 0) return error.Unsupported;
        var s: u64 = 0;
        while (s + ent <= size) : (s += ent) try others.append(arena, try int(u32, b, off + s));
    }
    // a reference inside a name to rewrite: one at its start is that
    // name (another entry with it, rewritten too), unless it is not a
    // library name; and one to a longer string whose tail is that name
    // ("xlibssl.so.3" for "libssl.so.3"), which the rewrite would change
    for (todo.items) |t| {
        const end = t[0] + t[1].len;
        for (others.items) |q| if (q >= t[0] and q < end) return error.TailMerged;
        for (names.items) |q| if (q > t[0] and q < end) return error.TailMerged;
        for (others.items) |q| if (q < t[0] and q + (try cstr(b, str_off + q)).len == end) return error.TailMerged;
        for (names.items) |q| if (q < t[0] and q + (try cstr(b, str_off + q)).len == end) return error.TailMerged;
    }
    for (todo.items) |t| {
        @memcpy(b[@intCast(str_off + t[0])..][0..t[1].len], t[1]);
        for (base_hash.items) |h| {
            if (h[0] == t[0]) mem.writeInt(u32, b[@intCast(h[1])..][0..4], elfHash(t[1]), .little);
        }
    }
    return todo.items.len;
}

/// The SysV ELF hash of `name` (vd_hash, vna_hash).
pub fn elfHash(name: []const u8) u32 {
    var h: u32 = 0;
    for (name) |c| {
        h = (h << 4) +% c;
        const g = h & 0xf0000000;
        if (g != 0) h ^= g >> 24;
        h &= ~g;
    }
    return h;
}

/// Thin 64-bit Mach-O: the dylib commands that load another library.
fn machoNeeded(arena: mem.Allocator, b: []const u8) Error![]const []const u8 {
    const ncmds = try int(u32, b, 16);
    var off: u64 = 32;
    var out: std.ArrayList([]const u8) = .empty;
    var k: u32 = 0;
    while (k < ncmds) : (k += 1) {
        const cmd = try int(u32, b, off);
        const size = try int(u32, b, off + 4);
        if (size < 8) return error.Truncated;
        switch (cmd) {
            // LC_LOAD_DYLIB, LC_LOAD_WEAK_DYLIB, LC_REEXPORT_DYLIB,
            // LC_LAZY_LOAD_DYLIB, LC_LOAD_UPWARD_DYLIB
            0xc, 0x80000018, 0x8000001f, 0x20, 0x80000023 => {
                const name_off = try int(u32, b, off + 8);
                if (name_off >= size or off + size > b.len) return error.Truncated;
                const field = b[@intCast(off + name_off)..@intCast(off + size)];
                try out.append(arena, field[0 .. mem.indexOfScalar(u8, field, 0) orelse field.len]);
            },
            else => {},
        }
        off += size;
    }
    return out.items;
}

/// A universal (fat) Mach-O: the dependent dylibs of its thin 64-bit
/// slices, each name once, in slice order. conda-forge's libgcc 16.2.0
/// ships libgcc_s.1.1.dylib as a universal file with one slice, and
/// libgfortran (openblas's) names it.
fn fatNeeded(arena: mem.Allocator, b: []const u8) Error![]const []const u8 {
    const is64 = b[3] == 0xbf;
    const n = mem.readInt(u32, b[4..8], .big);
    const es: u64 = if (is64) 32 else 20; // fat_arch_64, fat_arch
    var out: std.ArrayList([]const u8) = .empty;
    var i: u64 = 0;
    while (i < n) : (i += 1) {
        const e = 8 + i * es;
        if (e + es > b.len) return error.Truncated;
        const at = b[@intCast(e)..];
        const off: u64 = if (is64) mem.readInt(u64, at[8..16], .big) else mem.readInt(u32, at[8..12], .big);
        const size: u64 = if (is64) mem.readInt(u64, at[16..24], .big) else mem.readInt(u32, at[12..16], .big);
        const end = std.math.add(u64, off, size) catch return error.Truncated;
        if (end > b.len) return error.Truncated;
        const slice = b[@intCast(off)..@intCast(end)];
        if (format(slice) != .macho) continue; // a 32-bit slice: no R platform's
        for (try machoNeeded(arena, slice)) |name| {
            for (out.items) |have| {
                if (mem.eql(u8, have, name)) break;
            } else try out.append(arena, name);
        }
    }
    return out.items;
}

/// PE32 or PE32+: the DLL names of the import directory (data directory
/// 1) and of the delay-import directory (13), each RVA mapped through the
/// section table.
fn peNeeded(arena: mem.Allocator, b: []const u8) Error![]const []const u8 {
    const pe = try int(u32, b, 0x3c);
    const nsect = try int(u16, b, pe + 6);
    const opt_size = try int(u16, b, pe + 20);
    const opt = pe + 24;
    const magic = try int(u16, b, opt);
    const dirs: u64 = switch (magic) {
        0x10b => opt + 96,
        0x20b => opt + 112,
        else => return error.Unsupported,
    };
    const ndirs = try int(u32, b, dirs - 4);
    const sects = opt + opt_size;
    const S = struct {
        b: []const u8,
        sects: u64,
        n: u16,
        fn file(s: @This(), rva: u32) Error!u64 {
            var i: u64 = 0;
            while (i < s.n) : (i += 1) {
                const h = s.sects + i * 40;
                const vsize = try int(u32, s.b, h + 8);
                const va = try int(u32, s.b, h + 12);
                const raw_size = try int(u32, s.b, h + 16);
                const raw = try int(u32, s.b, h + 20);
                if (rva >= va and rva < va + @max(vsize, raw_size)) return @as(u64, rva) - va + raw;
            }
            return error.Truncated;
        }
    };
    const s: S = .{ .b = b, .sects = sects, .n = nsect };
    var out: std.ArrayList([]const u8) = .empty;
    // import directory: 20-byte descriptors, the name's RVA at 12, up to
    // an empty one; delay-import directory: 32-byte ones, the name's RVA
    // at 4
    for ([_]struct { u64, u64, u64 }{ .{ 1, 20, 12 }, .{ 13, 32, 4 } }) |t| {
        if (ndirs <= t[0]) continue;
        const rva = try int(u32, b, dirs + t[0] * 8);
        if (rva == 0) continue;
        var d = try s.file(rva);
        while (true) : (d += t[1]) {
            const name_rva = try int(u32, b, d + t[2]);
            if (name_rva == 0) break;
            try out.append(arena, try cstr(b, try s.file(name_rva)));
        }
    }
    return out.items;
}

// ---------------------------------------------------------------------------
// `zig test zigbuild/tools/vendor.zig` (rzig's test.sh runs it): the
// readers on small binaries written here, then the closure on fake trees.

const testing = std.testing;

pub fn put(l: *std.ArrayList(u8), a: mem.Allocator, comptime T: type, v: T) !void {
    var b: [@sizeOf(T)]u8 = undefined;
    mem.writeInt(T, &b, v, .little);
    try l.appendSlice(a, &b);
}

/// An ELF64 shared object naming `libs` (DT_NEEDED): `testElfDyn`'s.
fn testElf(a: mem.Allocator, libs: []const []const u8) ![]u8 {
    return testElfDyn(a, .{ .needed = libs });
}

pub const TestDyn = struct {
    soname: ?[]const u8 = null,
    /// DT_RUNPATH
    runpath: ?[]const u8 = null,
    needed: []const []const u8 = &.{},
    /// Verneed entries: a file (a string of its own) and one version name
    verneed: []const [2][]const u8 = &.{},
    syms: []const []const u8 = &.{},
    /// one more symbol, named by the tail of needed[0] (from its 4th
    /// byte): a tail-merged string table
    merged: bool = false,
    /// one more symbol, named "x" ++ needed[0], whose tail is needed[0]'s
    /// DT_NEEDED string: the other way round
    merged_into: bool = false,
    /// no section headers
    no_shdrs: bool = false,
    /// a Verdef section whose base definition names `soname` (by
    /// DT_SONAME's string), as a versioned library's
    verdef_base: bool = false,
};

/// An ELF64 shared object as a linker writes one: a PT_LOAD at address
/// 0x10000 mapping the whole file, PT_DYNAMIC (DT_NEEDED, DT_SONAME, DT_RUNPATH,
/// DT_STRTAB, DT_STRSZ, DT_SYMTAB, DT_SYMENT, DT_VERNEED, DT_VERNEEDNUM),
/// .dynstr, .dynsym and .gnu.version_r, and section headers for the
/// first two.
pub fn testElfDyn(a: mem.Allocator, t: TestDyn) ![]u8 {
    var strtab: std.ArrayList(u8) = .empty;
    try strtab.append(a, 0);
    const S = struct {
        fn add(l: *std.ArrayList(u8), al: mem.Allocator, str: []const u8) !u32 {
            const o: u32 = @intCast(l.items.len);
            try l.appendSlice(al, str);
            try l.append(al, 0);
            return o;
        }
    };
    var need_offs: std.ArrayList(u32) = .empty;
    const into: ?u32 = if (t.merged_into) try S.add(&strtab, a, try mem.concat(a, u8, &.{ "x", t.needed[0] })) else null;
    for (t.needed, 0..) |l, i| try need_offs.append(a, if (i == 0 and into != null) into.? + 1 else try S.add(&strtab, a, l));
    const soname: ?u32 = if (t.soname) |n| try S.add(&strtab, a, n) else null;
    const runpath: ?u32 = if (t.runpath) |n| try S.add(&strtab, a, n) else null;
    var vn: std.ArrayList([2]u32) = .empty;
    for (t.verneed) |v| try vn.append(a, .{ try S.add(&strtab, a, v[0]), try S.add(&strtab, a, v[1]) });
    var syms: std.ArrayList(u32) = .empty;
    try syms.append(a, 0);
    for (t.syms) |n| try syms.append(a, try S.add(&strtab, a, n));
    if (t.merged) try syms.append(a, need_offs.items[0] + 3);
    if (into) |o| try syms.append(a, o);
    const base: u64 = 0x10000;
    const str_off: u64 = 64 + 2 * 56;
    const sym_off = mem.alignForward(u64, str_off + strtab.items.len, 8);
    const vn_off = mem.alignForward(u64, sym_off + syms.items.len * 24, 8);
    const vd_off = mem.alignForward(u64, vn_off + vn.items.len * 32, 8);
    const vd_size: u64 = if (t.verdef_base) 28 else 0;
    const ndyn = need_offs.items.len + @intFromBool(soname != null) + @intFromBool(runpath != null) + 4 + @as(usize, if (vn.items.len > 0) 2 else 0) + @as(usize, if (t.verdef_base) 2 else 0) + 1;
    const dyn_off = mem.alignForward(u64, vd_off + vd_size, 8);
    const sh_off = dyn_off + ndyn * 16;
    const total = sh_off + @as(u64, if (t.no_shdrs) 0 else 3 * 64);
    var f: std.ArrayList(u8) = .empty;
    try f.appendSlice(a, &.{ 0x7f, 'E', 'L', 'F', 2, 1, 1, 0 });
    try f.appendNTimes(a, 0, 8);
    try put(&f, a, u16, 3); // ET_DYN
    try put(&f, a, u16, 0x3e);
    try put(&f, a, u32, 1);
    try put(&f, a, u64, 0); // entry
    try put(&f, a, u64, 64); // phoff
    try put(&f, a, u64, if (t.no_shdrs) 0 else sh_off); // shoff
    try put(&f, a, u32, 0);
    try put(&f, a, u16, 64);
    try put(&f, a, u16, 56);
    try put(&f, a, u16, 2);
    try put(&f, a, u16, 64);
    try put(&f, a, u16, if (t.no_shdrs) 0 else 3);
    try put(&f, a, u16, 0);
    for ([_][3]u64{ .{ 1, 0, base }, .{ 2, dyn_off, base + dyn_off } }) |ph| {
        try put(&f, a, u32, @intCast(ph[0]));
        try put(&f, a, u32, 4);
        try put(&f, a, u64, ph[1]);
        try put(&f, a, u64, ph[2]);
        try put(&f, a, u64, ph[2]);
        const sz = if (ph[0] == 1) total else ndyn * 16;
        try put(&f, a, u64, sz);
        try put(&f, a, u64, sz);
        try put(&f, a, u64, 8);
    }
    try f.appendSlice(a, strtab.items);
    try f.appendNTimes(a, 0, sym_off - f.items.len);
    for (syms.items) |n| {
        try put(&f, a, u32, n);
        try f.appendNTimes(a, 0, 20);
    }
    try f.appendNTimes(a, 0, vn_off - f.items.len);
    for (vn.items, 0..) |v, i| {
        try put(&f, a, u16, 1); // vn_version
        try put(&f, a, u16, 1); // vn_cnt
        try put(&f, a, u32, v[0]); // vn_file
        try put(&f, a, u32, 16); // vn_aux
        try put(&f, a, u32, if (i + 1 < vn.items.len) 32 else 0); // vn_next
        try put(&f, a, u32, 0); // vna_hash
        try put(&f, a, u16, 0); // vna_flags
        try put(&f, a, u16, @intCast(2 + i)); // vna_other
        try put(&f, a, u32, v[1]); // vna_name
        try put(&f, a, u32, 0); // vna_next
    }
    try f.appendNTimes(a, 0, vd_off - f.items.len);
    if (t.verdef_base) {
        try put(&f, a, u16, 1); // vd_version
        try put(&f, a, u16, 1); // vd_flags: VER_FLG_BASE
        try put(&f, a, u16, 1); // vd_ndx
        try put(&f, a, u16, 1); // vd_cnt
        try put(&f, a, u32, elfHash(t.soname.?)); // vd_hash
        try put(&f, a, u32, 20); // vd_aux
        try put(&f, a, u32, 0); // vd_next
        try put(&f, a, u32, soname.?); // vda_name
        try put(&f, a, u32, 0); // vda_next
    }
    try f.appendNTimes(a, 0, dyn_off - f.items.len);
    for (need_offs.items) |o| {
        try put(&f, a, i64, 1);
        try put(&f, a, u64, o);
    }
    if (soname) |o| {
        try put(&f, a, i64, 14);
        try put(&f, a, u64, o);
    }
    if (runpath) |o| {
        try put(&f, a, i64, 29);
        try put(&f, a, u64, o);
    }
    for ([_][2]u64{ .{ 5, base + str_off }, .{ 10, strtab.items.len }, .{ 6, base + sym_off }, .{ 11, 24 } }) |d| {
        try put(&f, a, i64, @intCast(d[0]));
        try put(&f, a, u64, d[1]);
    }
    if (vn.items.len > 0) {
        try put(&f, a, i64, 0x6ffffffe);
        try put(&f, a, u64, base + vn_off);
        try put(&f, a, i64, 0x6fffffff);
        try put(&f, a, u64, vn.items.len);
    }
    if (t.verdef_base) {
        try put(&f, a, i64, 0x6ffffffc);
        try put(&f, a, u64, base + vd_off);
        try put(&f, a, i64, 0x6ffffffd);
        try put(&f, a, u64, 1);
    }
    try put(&f, a, i64, 0);
    try put(&f, a, u64, 0);
    if (!t.no_shdrs) {
        try f.appendNTimes(a, 0, 64); // SHT_NULL
        // .dynstr (SHT_STRTAB), .dynsym (SHT_DYNSYM, linked to it)
        for ([_][6]u64{ .{ 3, str_off, strtab.items.len, 0, 1, 0 }, .{ 11, sym_off, syms.items.len * 24, 1, 8, 24 } }) |sh| {
            try put(&f, a, u32, 0);
            try put(&f, a, u32, @intCast(sh[0]));
            try put(&f, a, u64, 2); // SHF_ALLOC
            try put(&f, a, u64, base + sh[1]);
            try put(&f, a, u64, sh[1]);
            try put(&f, a, u64, sh[2]);
            try put(&f, a, u32, @intCast(sh[3]));
            try put(&f, a, u32, 0);
            try put(&f, a, u64, sh[4]);
            try put(&f, a, u64, sh[5]);
        }
    }
    return f.items;
}

pub const Cmd = struct { u32, []const u8 };

/// A thin x86_64 Mach-O dylib: its own id, then `cmds` (command, name).
pub fn testMacho(a: mem.Allocator, id: []const u8, cmds: []const Cmd) ![]u8 {
    var body: std.ArrayList(u8) = .empty;
    var n: u32 = 0;
    const all = try a.alloc(Cmd, cmds.len + 2);
    all[0] = .{ 0xd, id }; // LC_ID_DYLIB
    @memcpy(all[1 .. cmds.len + 1], cmds);
    all[cmds.len + 1] = .{ 0x8000001c, "@loader_path/../lib" }; // LC_RPATH
    for (all) |c| {
        const is_rpath = c[0] == 0x8000001c;
        const hdr: u32 = if (is_rpath) 12 else 24;
        const size: u32 = @intCast(mem.alignForward(usize, hdr + c[1].len + 1, 8));
        try put(&body, a, u32, c[0]);
        try put(&body, a, u32, size);
        try put(&body, a, u32, hdr);
        if (!is_rpath) {
            try put(&body, a, u32, 2);
            try put(&body, a, u32, 0x10000);
            try put(&body, a, u32, 0x10000);
        }
        try body.appendSlice(a, c[1]);
        try body.appendNTimes(a, 0, size - hdr - c[1].len);
        n += 1;
    }
    var f: std.ArrayList(u8) = .empty;
    try f.appendSlice(a, &.{ 0xcf, 0xfa, 0xed, 0xfe });
    try put(&f, a, u32, 0x01000007);
    try put(&f, a, u32, 3);
    try put(&f, a, u32, 6); // MH_DYLIB
    try put(&f, a, u32, n);
    try put(&f, a, u32, @intCast(body.items.len));
    try put(&f, a, u32, 0);
    try put(&f, a, u32, 0);
    try f.appendSlice(a, body.items);
    return f.items;
}

/// A PE32+ image importing `imports` and delay-importing `delayed`, one
/// section at RVA 0x2000, file offset 0x200.
pub fn testPe(a: mem.Allocator, imports: []const []const u8, delayed: []const []const u8) ![]u8 {
    const va: u32 = 0x2000;
    const raw: u32 = 0x200;
    const imp_size: u32 = @intCast((imports.len + 1) * 20);
    const dly_size: u32 = @intCast((delayed.len + 1) * 32);
    var names: std.ArrayList(u8) = .empty;
    var name_rvas: std.ArrayList(u32) = .empty;
    const names_rva = va + imp_size + dly_size;
    for ([_][]const []const u8{ imports, delayed }) |list| {
        for (list) |n| {
            try name_rvas.append(a, names_rva + @as(u32, @intCast(names.items.len)));
            try names.appendSlice(a, n);
            try names.append(a, 0);
        }
    }
    var sect: std.ArrayList(u8) = .empty;
    for (imports, 0..) |_, i| {
        try sect.appendNTimes(a, 0, 12);
        try put(&sect, a, u32, name_rvas.items[i]);
        try put(&sect, a, u32, 0);
    }
    try sect.appendNTimes(a, 0, 20);
    for (delayed, 0..) |_, i| {
        try put(&sect, a, u32, 1);
        try put(&sect, a, u32, name_rvas.items[imports.len + i]);
        try sect.appendNTimes(a, 0, 24);
    }
    try sect.appendNTimes(a, 0, 32);
    try sect.appendSlice(a, names.items);
    var f: std.ArrayList(u8) = .empty;
    try f.appendSlice(a, "MZ");
    try f.appendNTimes(a, 0, 0x3a);
    try put(&f, a, u32, 0x40);
    try f.appendSlice(a, "PE\x00\x00");
    try put(&f, a, u16, 0x8664);
    try put(&f, a, u16, 1);
    try f.appendNTimes(a, 0, 12);
    try put(&f, a, u16, 240);
    try put(&f, a, u16, 0x2022);
    // optional header (PE32+): magic, then zeros to NumberOfRvaAndSizes
    try put(&f, a, u16, 0x20b);
    try f.appendNTimes(a, 0, 106);
    try put(&f, a, u32, 16);
    var d: usize = 0;
    while (d < 16) : (d += 1) {
        const rva: u32, const size: u32 = switch (d) {
            1 => .{ va, imp_size },
            13 => if (delayed.len > 0) .{ va + imp_size, dly_size } else .{ 0, 0 },
            else => .{ 0, 0 },
        };
        try put(&f, a, u32, rva);
        try put(&f, a, u32, size);
    }
    try f.appendSlice(a, ".rdata\x00\x00");
    try put(&f, a, u32, @intCast(sect.items.len));
    try put(&f, a, u32, va);
    try put(&f, a, u32, @intCast(mem.alignForward(usize, sect.items.len, 0x200)));
    try put(&f, a, u32, raw);
    try f.appendNTimes(a, 0, 16);
    try f.appendNTimes(a, 0, raw - f.items.len);
    try f.appendSlice(a, sect.items);
    try f.appendNTimes(a, 0, mem.alignForward(usize, f.items.len, 0x200) - f.items.len);
    return f.items;
}

fn expectNames(want: []const []const u8, got: []const []const u8) !void {
    try testing.expectEqual(want.len, got.len);
    for (want, got) |w, g| try testing.expectEqualStrings(w, g);
}

/// `vendor lapack-names [--expect <list>] <file>...`
fn lapackNamesMain(arena: mem.Allocator, io: Io, args: []const []const u8) !u8 {
    var expect: ?[]const u8 = null;
    var files = args;
    if (files.len >= 2 and mem.eql(u8, files[0], "--expect")) {
        expect = files[1];
        files = files[2..];
    }
    if (files.len == 0) {
        std.debug.print("{s}", .{usage});
        return 2;
    }
    var all: std.ArrayList([]const u8) = .empty;
    for (files) |f| {
        const text = try Dir.cwd().readFileAlloc(io, f, arena, .limited(64 << 20));
        try lapackNames(arena, text, mem.endsWith(u8, f, ".f90"), &all);
    }
    const got = try sortUnique(arena, all.items);
    if (expect) |e| {
        const text = try Dir.cwd().readFileAlloc(io, e, arena, .limited(1 << 20));
        var want: std.ArrayList([]const u8) = .empty;
        var it = mem.tokenizeAny(u8, text, " \t\r\n");
        while (it.next()) |n| try want.append(arena, n);
        const w = try sortUnique(arena, want.items);
        var bad: usize = 0;
        for (got) |n| if (!contains(w, n)) {
            std.debug.print("error: Rlapack defines {s}, which rspec.rlapack_names lacks\n", .{n});
            bad += 1;
        };
        for (w) |n| if (!contains(got, n)) {
            std.debug.print("error: rspec.rlapack_names has {s}, which Rlapack's sources do not define\n", .{n});
            bad += 1;
        };
        if (bad > 0) {
            std.debug.print("error: rspec.rlapack_names is not Rlapack's names ({d} in the sources, {d} listed): regenerate it with `vendor lapack-names <files>`\n", .{ got.len, w.len });
            return 1;
        }
        return 0;
    }
    var o: std.ArrayList(u8) = .empty;
    try o.appendSlice(arena, "pub const rlapack_names = [_][]const u8{\n");
    var k: usize = 0;
    while (k < got.len) : (k += 6) {
        try o.appendSlice(arena, "   ");
        for (got[k..@min(k + 6, got.len)]) |n| try o.print(arena, " \"{s}\",", .{n});
        try o.appendSlice(arena, "\n");
    }
    try o.appendSlice(arena, "};\n");
    try Io.File.stdout().writeStreamingAll(io, o.items);
    return 0;
}

fn contains(sorted: []const []const u8, n: []const u8) bool {
    for (sorted) |x| if (mem.eql(u8, x, n)) return true;
    return false;
}

fn sortUnique(arena: mem.Allocator, items: []const []const u8) ![]const []const u8 {
    const a = try arena.dupe([]const u8, items);
    mem.sort([]const u8, a, {}, struct {
        fn lt(_: void, x: []const u8, y: []const u8) bool {
            return mem.lessThan(u8, x, y);
        }
    }.lt);
    var n: usize = 0;
    for (a) |x| {
        if (n > 0 and mem.eql(u8, a[n - 1], x)) continue;
        a[n] = x;
        n += 1;
    }
    return a[0..n];
}

/// The external procedure names one Fortran source defines: a statement
/// whose words before SUBROUTINE or FUNCTION are only prefixes and a type
/// (`RECURSIVE`, `DOUBLE PRECISION`, `COMPLEX*16`, `real(wp)`...), outside
/// a MODULE. Fixed form (.f): a C, c, * or ! in column 1 is a comment.
pub fn lapackNames(arena: mem.Allocator, text: []const u8, free_form: bool, out: *std.ArrayList([]const u8)) !void {
    var in_module = false;
    var lines = mem.splitScalar(u8, text, '\n');
    while (lines.next()) |raw| {
        if (!free_form and raw.len > 0 and mem.indexOfScalar(u8, "Cc*!", raw[0]) != null) continue;
        const code = if (mem.indexOfScalar(u8, raw, '!')) |k| raw[0..k] else raw;
        var up_buf: [512]u8 = undefined;
        const t = mem.trim(u8, code, " \t\r");
        if (t.len == 0 or t.len > up_buf.len) continue;
        const up = std.ascii.upperString(&up_buf, t);
        var words = mem.tokenizeAny(u8, up, " \t(),*=");
        const first = words.next() orelse continue;
        if (mem.eql(u8, first, "MODULE")) {
            const second = words.next() orelse "";
            if (!mem.eql(u8, second, "PROCEDURE")) in_module = true;
            continue;
        }
        if (mem.eql(u8, first, "ENDMODULE") or (mem.eql(u8, first, "END") and mem.eql(u8, words.next() orelse "", "MODULE"))) {
            in_module = false;
            continue;
        }
        if (in_module) continue;
        words.reset();
        while (words.next()) |word| {
            if (mem.eql(u8, word, "SUBROUTINE") or mem.eql(u8, word, "FUNCTION")) {
                const name = words.next() orelse break;
                const lower = try arena.alloc(u8, name.len + 1);
                _ = std.ascii.lowerString(lower, name);
                lower[name.len] = '_';
                try out.append(arena, lower);
                break;
            }
            const prefix = [_][]const u8{ "RECURSIVE", "PURE", "ELEMENTAL", "IMPURE", "DOUBLE", "PRECISION", "COMPLEX", "INTEGER", "LOGICAL", "REAL", "CHARACTER", "KIND", "LEN", "WP", "DP", "SP" };
            const ok = for (prefix) |pfx| {
                if (mem.eql(u8, word, pfx)) break true;
            } else for (word) |c| {
                if (!std.ascii.isDigit(c)) break false;
            } else true;
            if (!ok) break;
        }
    }
}

test "lapack-names: fixed and free form, types and prefixes, no comments, no END lines, no module procedures" {
    const a = testing.allocator;
    var arena_state = std.heap.ArenaAllocator.init(a);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var out: std.ArrayList([]const u8) = .empty;
    try lapackNames(arena,
        \\*> \brief DGESV
        \\      SUBROUTINE DGESV( N, NRHS, A, LDA, IPIV, B, LDB, INFO )
        \\      END SUBROUTINE DGESV
        \\      DOUBLE PRECISION FUNCTION DLAMCH( CMACH )
        \\      COMPLEX*16 FUNCTION ZLADIV( X, Y )
        \\      INTEGER          FUNCTION ILAENV( ISPEC, NAME )
        \\c     SUBROUTINE COMMENTED
        \\      CALL XERBLA( 'DGESV ', -INFO )
        \\      RECURSIVE SUBROUTINE DGETRF2( M, N, A, LDA, IPIV, INFO )
        \\
    , false, &out);
    try lapackNames(arena,
        \\module LA_XISNAN
        \\   logical function DISNAN( x )
        \\   end function DISNAN
        \\end module LA_XISNAN
        \\subroutine DLARTG( f, g, c, s, r ) ! the f90 one
        \\   real(wp) function DLAPY( x )
        \\
    , true, &out);
    const got = try sortUnique(arena, out.items);
    const want = [_][]const u8{ "dgesv_", "dgetrf2_", "dlamch_", "dlapy_", "dlartg_", "ilaenv_", "zladiv_" };
    try testing.expectEqual(want.len, got.len);
    for (want, got) |w, g| try testing.expectEqualStrings(w, g);
}

test "needed: ELF's DT_NEEDED through PT_LOAD; Mach-O's dependent dylibs, not its id; PE's imports and delay imports" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const elf = try testElf(a, &.{ "libR.so", "libstdc++.so.6", "libc.so.6" });
    try testing.expectEqual(Format.elf, format(elf).?);
    try expectNames(&.{ "libR.so", "libstdc++.so.6", "libc.so.6" }, try needed(a, elf));
    try expectNames(&.{}, try needed(a, try testElf(a, &.{})));
    const macho = try testMacho(a, "@rpath/libreadline.8.dylib", &.{
        .{ 0xc, "@rpath/libncurses.6.dylib" },
        .{ 0x80000018, "/env/lib/libz.1.dylib" },
        .{ 0x8000001f, "/env/lib/libtinfo.6.dylib" },
        .{ 0x80000023, "@rpath/libup.dylib" },
        .{ 0xc, "/usr/lib/libSystem.B.dylib" },
    });
    try testing.expectEqual(Format.macho, format(macho).?);
    try expectNames(&.{ "@rpath/libncurses.6.dylib", "/env/lib/libz.1.dylib", "/env/lib/libtinfo.6.dylib", "@rpath/libup.dylib", "/usr/lib/libSystem.B.dylib" }, try needed(a, macho));
    const pe = try testPe(a, &.{ "R.dll", "zlib1.dll", "KERNEL32.dll" }, &.{"libcurl.dll"});
    try testing.expectEqual(Format.pe, format(pe).?);
    try expectNames(&.{ "R.dll", "zlib1.dll", "KERNEL32.dll", "libcurl.dll" }, try needed(a, pe));
    try expectNames(&.{"KERNEL32.dll"}, try needed(a, try testPe(a, &.{"KERNEL32.dll"}, &.{})));
    try testing.expectError(error.Unsupported, needed(a, "#!/bin/sh\n"));
    try testing.expectError(error.Truncated, needed(a, elf[0..100]));
}

test "needed: a universal Mach-O's slices, each name once (conda-forge's libgcc_s.1.1.dylib); a Java class is no binary" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const x = try testMacho(a, "@rpath/libgcc_s.1.1.dylib", &.{.{ 0xc, "/usr/lib/libSystem.B.dylib" }});
    const y = try testMacho(a, "@rpath/libgcc_s.1.1.dylib", &.{ .{ 0xc, "/usr/lib/libSystem.B.dylib" }, .{ 0xc, "@rpath/libx.dylib" } });
    var fat: std.ArrayList(u8) = .empty;
    try fat.appendSlice(a, &.{ 0xca, 0xfe, 0xba, 0xbe, 0, 0, 0, 2 });
    const first: u32 = 8 + 2 * 20;
    for ([_]struct { u32, []const u8, u32 }{ .{ 0x01000007, x, first }, .{ 0x0100000c, y, first + @as(u32, @intCast(x.len)) } }) |s| {
        var w: [20]u8 = @splat(0);
        mem.writeInt(u32, w[0..4], s[0], .big);
        mem.writeInt(u32, w[8..12], s[2], .big);
        mem.writeInt(u32, w[12..16], @intCast(s[1].len), .big);
        try fat.appendSlice(a, &w);
    }
    try fat.appendSlice(a, x);
    try fat.appendSlice(a, y);
    try testing.expectEqual(Format.fat, format(fat.items).?);
    try expectNames(&.{ "/usr/lib/libSystem.B.dylib", "@rpath/libx.dylib" }, try needed(a, fat.items));
    try testing.expectError(error.Truncated, needed(a, fat.items[0 .. fat.items.len - 8]));
    try testing.expectEqual(@as(?Format, null), format("\xca\xfe\xba\xbe\x00\x00\x00\x34"));
}

fn testWrite(dir: Dir, path: []const u8, data: []const u8) !void {
    if (std.fs.path.dirname(path)) |d| try dir.createDirPath(testing.io, d);
    try dir.writeFile(testing.io, .{ .sub_path = path, .data = data });
}

test "linux: the closure from the tree's ELF files, copies once each; remove takes back only what the env has" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io = testing.io;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const t = tmp.dir;
    try testWrite(t, "env/lib/libA.so.1", try testElf(a, &.{ "libB.so.2", "libc.so.6" }));
    try testWrite(t, "env/lib/libB.so.2", try testElf(a, &.{"libA.so.1"}));
    try testWrite(t, "env/lib/libunused.so", try testElf(a, &.{}));
    try testWrite(t, "pre/lib/R/lib/libR.so", try testElf(a, &.{ "libA.so.1", "libm.so.6" }));
    try testWrite(t, "pre/lib/R/library/stats/libs/stats.so", try testElf(a, &.{ "libR.so", "libB.so.2" }));
    try testWrite(t, "pre/lib/R/etc/Makeconf", "CC = zig-cc\n");
    try testWrite(t, "pre/lib/stale.so.1", "an older copy");
    try testWrite(t, "env/lib/stale.so.1", try testElf(a, &.{}));
    const root = try t.realPathFileAlloc(io, ".", a);
    const o: Options = .{ .prefix = try std.fmt.allocPrint(a, "{s}/pre", .{root}), .env = try std.fmt.allocPrint(a, "{s}/env", .{root}), .os = .linux };
    try testing.expectEqual(@as(usize, 1), try remove(a, io, o));
    const copied = try copy(a, io, o);
    try testing.expectEqual(@as(usize, 2), copied.len);
    try testing.expectEqualSlices(u8, try t.readFileAlloc(io, "env/lib/libA.so.1", a, .unlimited), try t.readFileAlloc(io, "pre/lib/libA.so.1", a, .unlimited));
    try t.access(io, "pre/lib/libB.so.2", .{});
    try testing.expectError(error.FileNotFound, t.access(io, "pre/lib/libunused.so", .{}));
    try testing.expectError(error.FileNotFound, t.access(io, "pre/lib/stale.so.1", .{}));
    try expectNames(&.{ try std.fmt.allocPrint(a, "{s}/lib/libA.so.1", .{o.prefix}), try std.fmt.allocPrint(a, "{s}/lib/libB.so.2", .{o.prefix}) }, try vendored(a, io, o));
    // a second copy adds nothing; remove takes both back
    try testing.expectEqual(@as(usize, 0), (try copy(a, io, o)).len);
    try testing.expectEqual(@as(usize, 2), try remove(a, io, o));
    try t.access(io, "pre/lib/R/lib/libR.so", .{});
}

test "Windows: every PE under the prefix into R_HOME/bin/x64; Tcl's DLLs stay in Tcl/bin; --omp adds libomp.dll" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io = testing.io;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const t = tmp.dir;
    const x64 = "pre/Library/lib/R/bin/x64";
    try testWrite(t, x64 ++ "/R.dll", try testPe(a, &.{ "zlib1.dll", "KERNEL32.dll", "tcl86t.dll" }, &.{}));
    try testWrite(t, x64 ++ "/Rscript.exe", try testPe(a, &.{"R.dll"}, &.{}));
    try testWrite(t, "pre/Library/lib/R/Tcl/bin/tcl86t.dll", try testPe(a, &.{"zlib1.dll"}, &.{}));
    try testWrite(t, "pre/Library/lib/R/library/curl/libs/x64/curl.dll", try testPe(a, &.{}, &.{"libcurl.dll"}));
    try testWrite(t, "env/Library/bin/zlib1.dll", try testPe(a, &.{"KERNEL32.dll"}, &.{}));
    try testWrite(t, "env/Library/bin/libcurl.dll", try testPe(a, &.{"zlib1.dll"}, &.{}));
    try testWrite(t, "env/Library/bin/tcl86t.dll", try testPe(a, &.{"zlib1.dll"}, &.{}));
    try testWrite(t, "env/Library/bin/libomp.dll", try testPe(a, &.{"KERNEL32.dll"}, &.{}));
    const root = try t.realPathFileAlloc(io, ".", a);
    const o: Options = .{ .prefix = try std.fmt.allocPrint(a, "{s}/pre", .{root}), .env = try std.fmt.allocPrint(a, "{s}/env", .{root}), .os = .windows, .omp = true };
    try testing.expectEqual(@as(usize, 3), (try copy(a, io, o)).len);
    for ([_][]const u8{ "zlib1.dll", "libcurl.dll", "libomp.dll" }) |n| try t.access(io, try std.fmt.allocPrint(a, "{s}/{s}", .{ x64, n }), .{});
    try testing.expectError(error.FileNotFound, t.access(io, x64 ++ "/tcl86t.dll", .{}));
    try testing.expectEqual(@as(usize, 3), try remove(a, io, o));
    try t.access(io, x64 ++ "/R.dll", .{});
}

test "Windows aarch64 (--r-arch none): the copies go into R_HOME/bin, which has no sub-architecture" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io = testing.io;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const t = tmp.dir;
    const bin = "pre/Library/lib/R/bin";
    try testWrite(t, bin ++ "/R.dll", try testPe(a, &.{ "zlib1.dll", "KERNEL32.dll" }, &.{}));
    try testWrite(t, bin ++ "/Rscript.exe", try testPe(a, &.{"R.dll"}, &.{}));
    try testWrite(t, "pre/Library/lib/R/library/curl/libs/curl.dll", try testPe(a, &.{}, &.{"libcurl.dll"}));
    try testWrite(t, "env/Library/bin/zlib1.dll", try testPe(a, &.{"KERNEL32.dll"}, &.{}));
    try testWrite(t, "env/Library/bin/libcurl.dll", try testPe(a, &.{"zlib1.dll"}, &.{}));
    const root = try t.realPathFileAlloc(io, ".", a);
    const o: Options = .{ .prefix = try std.fmt.allocPrint(a, "{s}/pre", .{root}), .env = try std.fmt.allocPrint(a, "{s}/env", .{root}), .os = .windows, .r_arch = "" };
    try testing.expectEqualStrings(try std.fmt.allocPrint(a, "{s}/pre/Library/lib/R/bin", .{root}), try destDir(a, o));
    try testing.expectEqual(@as(usize, 2), (try copy(a, io, o)).len);
    for ([_][]const u8{ "zlib1.dll", "libcurl.dll" }) |n| try t.access(io, try std.fmt.allocPrint(a, "{s}/{s}", .{ bin, n }), .{});
    try testing.expectError(error.FileNotFound, t.access(io, bin ++ "/x64", .{}));
    try testing.expectEqual(@as(usize, 2), try remove(a, io, o));
    try t.access(io, bin ++ "/R.dll", .{});
}

test "omp (the conda build on aarch64 Windows): libomp.dll alone into R_HOME/bin, again on a rerun (W19-OMP b)" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io = testing.io;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const t = tmp.dir;
    const bin = "env/Library/lib/R/bin";
    try testWrite(t, bin ++ "/R.dll", try testPe(a, &.{ "libomp.dll", "zlib1.dll", "KERNEL32.dll" }, &.{}));
    try testWrite(t, "env/Library/bin/zlib1.dll", try testPe(a, &.{"KERNEL32.dll"}, &.{}));
    try testWrite(t, "env/Library/bin/libomp.dll", try testPe(a, &.{"KERNEL32.dll"}, &.{}));
    const root = try t.realPathFileAlloc(io, ".", a);
    const env = try std.fmt.allocPrint(a, "{s}/env", .{root});
    const o: Options = .{ .prefix = env, .env = env, .os = .windows, .r_arch = "" };
    const want = try std.fmt.allocPrint(a, "{s}/{s}/libomp.dll", .{ root, bin });
    try testing.expectEqualStrings(want, try copyOmp(a, io, o));
    try testing.expectEqualStrings(want, try copyOmp(a, io, o));
    try t.access(io, bin ++ "/libomp.dll", .{});
    try testing.expectError(error.FileNotFound, t.access(io, bin ++ "/zlib1.dll", .{}));
    try t.deleteFile(io, "env/Library/bin/libomp.dll");
    try t.deleteFile(io, bin ++ "/libomp.dll");
    try testing.expectError(error.NoLibomp, copyOmp(a, io, o));
}

test "macOS: @rpath and env-lib names the env has; the system's and @loader_path's not" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io = testing.io;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const t = tmp.dir;
    const root = try t.realPathFileAlloc(io, ".", a);
    const env = try std.fmt.allocPrint(a, "{s}/env", .{root});
    try testWrite(t, "pre/lib/R/lib/libR.dylib", try testMacho(a, "@rpath/libR.dylib", &.{ .{ 0xc, "@rpath/libreadline.8.dylib" }, .{ 0xc, "/usr/lib/libSystem.B.dylib" }, .{ 0xc, "@loader_path/libRblas.dylib" } }));
    try testWrite(t, "env/lib/libreadline.8.dylib", try testMacho(a, "@rpath/libreadline.8.dylib", &.{.{ 0xc, "@rpath/libncurses.6.dylib" }}));
    try testWrite(t, "env/lib/libncurses.6.dylib", try testMacho(a, "@rpath/libncurses.6.dylib", &.{.{ 0x8000001f, "@rpath/libtinfo.6.dylib" }}));
    try testWrite(t, "env/lib/libtinfo.6.dylib", try testMacho(a, "@rpath/libtinfo.6.dylib", &.{}));
    try testWrite(t, "env/lib/libRblas.dylib", "not R's");
    const o: Options = .{ .prefix = try std.fmt.allocPrint(a, "{s}/pre", .{root}), .env = env, .os = .macos };
    try testing.expectEqual(@as(usize, 3), (try copy(a, io, o)).len);
    try t.access(io, "pre/lib/libtinfo.6.dylib", .{});
    try testing.expectError(error.FileNotFound, t.access(io, "pre/lib/libRblas.dylib", .{}));
    try testing.expectEqualStrings("libz.1.dylib", envName(try std.fmt.allocPrint(a, "{s}/lib/libz.1.dylib", .{env}), o).?);
    try testing.expect(envName("/usr/lib/libz.1.dylib", o) == null);
}

test "isInternetModule: lib/R/modules/internet.so, its directories by / or \\ (a walk on a Windows host)" {
    try testing.expect(isInternetModule("/t/pre/lib/R/modules/internet.so"));
    try testing.expect(isInternetModule("C:\\t\\pre/lib/R\\modules\\internet.so"));
    try testing.expect(!isInternetModule("/t/pre/lib/R/modules/lapack.so"));
    try testing.expect(!isInternetModule("/t/pre/lib/R/library/x/modules/internet.so.1"));
    try testing.expect(!isInternetModule("internet.so"));
}

test "privateName and envFileName: the first .so. (or a final .so) as .rz., and back" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try testing.expectEqualStrings("libcurl.rz.4", (try privateName(a, "libcurl.so.4")).?);
    try testing.expectEqualStrings("libicudata.rz.78.1", (try privateName(a, "libicudata.so.78.1")).?);
    try testing.expectEqualStrings("libomp.rz", (try privateName(a, "libomp.so")).?);
    try testing.expectEqualStrings("libsomething.rz.1", (try privateName(a, "libsomething.so.1")).?);
    try testing.expect((try privateName(a, "libcurl.4.dylib")) == null);
    try testing.expectEqualStrings("libcurl.so.4", try envFileName(a, "libcurl.rz.4"));
    try testing.expectEqualStrings("libz.so.1", try envFileName(a, "libz.so.1"));
    try testing.expectEqualStrings("libcurl.4.dylib", try envFileName(a, "libcurl.4.dylib"));
}

test "elfRename: DT_NEEDED, DT_SONAME, the base version definition (and its vd_hash) and vn_file get the private names; version and symbol names stay; a second run changes nothing" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const elf = try testElfDyn(a, .{
        .soname = "libcurl.so.4",
        .needed = &.{ "libssl.so.3", "libz.so.1", "libc.so.6" },
        .verneed = &.{ .{ "libssl.so.3", "OPENSSL_3.2.0" }, .{ "libc.so.6", "GLIBC_2.17" } },
        .syms = &.{ "curl_easy_init", "SSL_new" },
        .verdef_base = true,
    });
    const map = [_][2][]const u8{ .{ "libcurl.so.4", "libcurl.rz.4" }, .{ "libssl.so.3", "libssl.rz.3" } };
    var old_hash: [4]u8 = undefined;
    var new_hash: [4]u8 = undefined;
    mem.writeInt(u32, &old_hash, elfHash("libcurl.so.4"), .little);
    mem.writeInt(u32, &new_hash, elfHash("libcurl.rz.4"), .little);
    try testing.expect(mem.indexOf(u8, elf, &old_hash) != null);
    // SONAME and the base version definition (one string), DT_NEEDED and
    // vn_file (a string of its own here)
    try testing.expectEqual(@as(usize, 4), try elfRename(a, elf, &map));
    try testing.expect(mem.indexOf(u8, elf, &old_hash) == null and mem.indexOf(u8, elf, &new_hash) != null);
    // the hash of every glibc vna_hash for GLIBC_2.2.5
    try testing.expectEqual(@as(u32, 0x09691a75), elfHash("GLIBC_2.2.5"));
    try expectNames(&.{ "libssl.rz.3", "libz.so.1", "libc.so.6" }, try needed(a, elf));
    try testing.expect(mem.indexOf(u8, elf, "libssl.so.3") == null);
    try testing.expect(mem.indexOf(u8, elf, "libcurl.so.4") == null);
    try testing.expect(mem.indexOf(u8, elf, "libcurl.rz.4") != null);
    for ([_][]const u8{ "OPENSSL_3.2.0", "GLIBC_2.17", "curl_easy_init", "SSL_new", "libc.so.6" }) |n|
        try testing.expect(mem.indexOf(u8, elf, n) != null);
    const before = try a.dupe(u8, elf);
    try testing.expectEqual(@as(usize, 0), try elfRename(a, elf, &map));
    try testing.expectEqualSlices(u8, before, elf);
    // nothing to rename: no section headers needed
    const plain = try testElfDyn(a, .{ .needed = &.{"libz.so.1"}, .no_shdrs = true });
    try testing.expectEqual(@as(usize, 0), try elfRename(a, plain, &map));
}

test "elfRename: a symbol name inside a name to rename, or one whose tail is that name (a tail-merged string table), is refused, nothing changed; so is a file without section headers" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const map = [_][2][]const u8{.{ "libcurl.so.4", "libcurl.rz.4" }};
    const merged = try testElfDyn(a, .{ .needed = &.{"libcurl.so.4"}, .merged = true });
    const before = try a.dupe(u8, merged);
    try testing.expectError(error.TailMerged, elfRename(a, merged, &map));
    try testing.expectEqualSlices(u8, before, merged);
    const into = try testElfDyn(a, .{ .needed = &.{"libcurl.so.4"}, .merged_into = true });
    const into_before = try a.dupe(u8, into);
    try expectNames(&.{"libcurl.so.4"}, try needed(a, into));
    try testing.expectError(error.TailMerged, elfRename(a, into, &map));
    try testing.expectEqualSlices(u8, into_before, into);
    const bare = try testElfDyn(a, .{ .needed = &.{"libcurl.so.4"}, .no_shdrs = true });
    try testing.expectError(error.Unsupported, elfRename(a, bare, &map));
}

test "linux: internet.so's own closure and libfontconfig get private names, the shared libraries keep theirs; vendored and remove know them" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io = testing.io;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const t = tmp.dir;
    try testWrite(t, "env/lib/libcurl.so.4", try testElfDyn(a, .{ .soname = "libcurl.so.4", .needed = &.{ "libssl.so.3", "libz.so.1" }, .verneed = &.{.{ "libssl.so.3", "OPENSSL_3.2.0" }} }));
    try testWrite(t, "env/lib/libssl.so.3", try testElfDyn(a, .{ .soname = "libssl.so.3", .needed = &.{"libcrypto.so.3"}, .verneed = &.{.{ "libcrypto.so.3", "OPENSSL_3.6.0" }} }));
    try testWrite(t, "env/lib/libcrypto.so.3", try testElfDyn(a, .{ .soname = "libcrypto.so.3", .needed = &.{"libz.so.1"} }));
    try testWrite(t, "env/lib/libz.so.1", try testElfDyn(a, .{ .soname = "libz.so.1" }));
    try testWrite(t, "env/lib/libfontconfig.so.1", try testElfDyn(a, .{ .soname = "libfontconfig.so.1", .needed = &.{"libz.so.1"} }));
    try testWrite(t, "env/lib/libcairo.so.2", try testElfDyn(a, .{ .soname = "libcairo.so.2", .needed = &.{ "libfontconfig.so.1", "libz.so.1" } }));
    try testWrite(t, "pre/lib/R/lib/libR.so", try testElfDyn(a, .{ .needed = &.{ "libz.so.1", "libc.so.6" } }));
    try testWrite(t, "pre/lib/R/modules/internet.so", try testElfDyn(a, .{ .needed = &.{ "libR.so", "libcurl.so.4" } }));
    try testWrite(t, "pre/lib/R/library/grDevices/libs/cairo.so", try testElfDyn(a, .{ .needed = &.{ "libR.so", "libcairo.so.2", "libfontconfig.so.1" } }));
    const root = try t.realPathFileAlloc(io, ".", a);
    const o: Options = .{ .prefix = try std.fmt.allocPrint(a, "{s}/pre", .{root}), .env = try std.fmt.allocPrint(a, "{s}/env", .{root}), .os = .linux };
    try testing.expectEqual(@as(usize, 6), (try copy(a, io, o)).len);
    for ([_][]const u8{ "libcurl.so.4", "libssl.so.3", "libcrypto.so.3", "libfontconfig.so.1" }) |n|
        try testing.expectError(error.FileNotFound, t.access(io, try std.fmt.allocPrint(a, "pre/lib/{s}", .{n}), .{}));
    const rd = struct {
        fn names(al: mem.Allocator, d: Dir, p: []const u8) ![]const []const u8 {
            return needed(al, try d.readFileAlloc(testing.io, p, al, .unlimited));
        }
    }.names;
    try expectNames(&.{ "libR.so", "libcurl.rz.4" }, try rd(a, t, "pre/lib/R/modules/internet.so"));
    try expectNames(&.{ "libR.so", "libcairo.so.2", "libfontconfig.rz.1" }, try rd(a, t, "pre/lib/R/library/grDevices/libs/cairo.so"));
    try expectNames(&.{ "libssl.rz.3", "libz.so.1" }, try rd(a, t, "pre/lib/libcurl.rz.4"));
    try expectNames(&.{"libcrypto.rz.3"}, try rd(a, t, "pre/lib/libssl.rz.3"));
    try expectNames(&.{ "libfontconfig.rz.1", "libz.so.1" }, try rd(a, t, "pre/lib/libcairo.so.2"));
    const curl = try t.readFileAlloc(io, "pre/lib/libcurl.rz.4", a, .unlimited);
    try testing.expect(mem.indexOf(u8, curl, "libcurl.so.4") == null and mem.indexOf(u8, curl, "libssl.so.3") == null);
    // the libz copy is shared: R's libR needs it too
    try t.access(io, "pre/lib/libz.so.1", .{});
    try testing.expectEqual(@as(usize, 6), (try vendored(a, io, o)).len);
    // a second copy adds and changes nothing; remove takes all back
    const again = try t.readFileAlloc(io, "pre/lib/R/modules/internet.so", a, .unlimited);
    try testing.expectEqual(@as(usize, 0), (try copy(a, io, o)).len);
    try testing.expectEqualSlices(u8, again, try t.readFileAlloc(io, "pre/lib/R/modules/internet.so", a, .unlimited));
    try testing.expectEqual(@as(usize, 6), try remove(a, io, o));
    // a reinstalled module, the copies removed: the same result
    try testWrite(t, "pre/lib/R/modules/internet.so", try testElfDyn(a, .{ .needed = &.{ "libR.so", "libcurl.so.4" } }));
    try testing.expectEqual(@as(usize, 6), (try copy(a, io, o)).len);
    try expectNames(&.{ "libR.so", "libcurl.rz.4" }, try rd(a, t, "pre/lib/R/modules/internet.so"));
    try t.access(io, "pre/lib/libcrypto.rz.3", .{});
}
