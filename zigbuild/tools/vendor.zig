//! vendor: the env's shared libraries R's binaries need, copied into the
//! installed tree, so it runs on its own (feat-no-host-paths F1.3, F1.7:
//! the tree zig build installs is the tree that ships, on every OS, and
//! every check runs on it). build.zig runs it twice (b15-rzig RV7; it
//! replaced scripts/vendor-libs.sh):
//!
//!   vendor remove <prefix> <env> [--os <os>]
//!   vendor copy <prefix> <env> [--os <os>] [--omp] [--strip <strip>]
//!
//! remove, before the bootstrap: what an earlier run copied, recognised
//! by name (`vendored`): unix, every file or link directly in
//! <prefix>/lib (R's build installs only directories there) whose name
//! the env's lib/ has; Windows, every DLL in R_HOME/bin/x64
//! (<prefix>/Library/lib/R/bin/x64, beside R's own DLLs, none of which has
//! a namesake in the env) whose name the env's Library/bin has. The build
//! runs R from the tree, and a copy there comes before the env's library
//! (Windows: bin/x64 before PATH; macOS: the rpath before the fallback
//! path): after a `pixi update` it would be the env's old one. A library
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
//! - macOS: `@rpath/<name>` and `<env>/lib/<name>` names the env's lib/
//!   has, copied the same way, without strip. A copy that names another
//!   library by the env's absolute path (the full variant's libncurses
//!   re-exports libtinfo so) gets `@loader_path/<name>` instead, by
//!   /usr/bin/install_name_tool, then an ad hoc signature by
//!   /usr/bin/codesign (the change voids the old one): the stated macOS
//!   exception, as build.zig's xcrun (b15 D3 a).
//! - Windows: every PE file in the tree (R's own, rzig's in bin/toolchain,
//!   and the Tcl DLLs in R_HOME/Tcl/bin: tcl86t.dll needs zlib1.dll), and
//!   with --omp libomp.dll (packages get OpenMP: the variant table's
//!   openmp_pkgs), each DLL the env's Library/bin has copied into
//!   R_HOME/bin/x64, where the loader looks first. The Tcl DLLs stay only
//!   in Tcl/bin, CRAN's layout: a copy in bin/x64 wins the search order
//!   but then looks for init.tcl relative to itself and fails.
//!
//! Both are no-ops when the prefix is the env (the conda build, whose
//! packages provide the libraries): build.zig does not run them then.
//! --os names the tree's OS (default this machine's), so a tree of
//! another OS can be checked here.
const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;
const Dir = Io.Dir;
const mem = std.mem;

pub const Os = enum { linux, macos, windows };

const usage =
    \\usage: vendor remove <prefix> <env> [--os linux|macos|windows]
    \\       vendor copy <prefix> <env> [--os linux|macos|windows] [--omp] [--strip <strip>]
    \\
;

pub fn main(init: std.process.Init) !u8 {
    const arena = init.arena.allocator();
    const io = init.io;
    const args = try init.minimal.args.toSlice(arena);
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
        } else if ((mem.eql(u8, a, "--os") or mem.eql(u8, a, "--strip")) and i + 1 < args.len) {
            i += 1;
            if (mem.eql(u8, a, "--strip")) {
                o.strip = args[i];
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
    /// linux: the program run as `<strip> --strip-debug <copy>`; null: none
    strip: ?[]const u8 = null,
};

/// Where the copies go: <prefix>/lib (unix), R_HOME/bin/x64 (Windows).
fn destDir(arena: mem.Allocator, o: Options) ![]const u8 {
    return if (o.os == .windows)
        std.fmt.allocPrint(arena, "{s}/Library/lib/R/bin/x64", .{o.prefix})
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
        const in_env = try std.fmt.allocPrint(arena, "{s}/{s}", .{ env, e.name });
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

/// Removes what `vendored` finds; how many.
pub fn remove(arena: mem.Allocator, io: Io, o: Options) !usize {
    const files = try vendored(arena, io, o);
    for (files) |f| try Dir.cwd().deleteFile(io, f);
    return files.len;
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
    var i: usize = 0;
    while (i < bins.items.len) : (i += 1) {
        const f = bins.items[i];
        const names = try neededOf(arena, io, f);
        for (names) |n| {
            const name = envName(n, o) orelse continue;
            if (o.os == .windows and (std.ascii.eqlIgnoreCase(name, "tcl86t.dll") or std.ascii.eqlIgnoreCase(name, "tk86t.dll"))) continue;
            const from = try std.fmt.allocPrint(arena, "{s}/{s}", .{ env, name });
            if (!isFile(io, from)) continue;
            const to = try std.fmt.allocPrint(arena, "{s}/{s}", .{ dest, std.fs.path.basenamePosix(name) });
            if (exists(io, to) or isLink(io, to)) continue;
            try copyOne(io, from, to, o);
            try bins.append(arena, to);
            try copied.append(arena, to);
        }
    }
    if (o.os == .macos) try loaderPaths(arena, io, o, dest);
    return copied.items;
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

fn int(comptime T: type, bytes: []const u8, off: u64) Error!T {
    if (off + @sizeOf(T) > bytes.len) return error.Truncated;
    return mem.readInt(T, bytes[@intCast(off)..][0..@sizeOf(T)], .little);
}

fn cstr(bytes: []const u8, off: u64) Error![]const u8 {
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
    const addr = strtab orelse return error.Truncated;
    // the file offset of that address: the PT_LOAD that holds it
    const str_off = blk: {
        k = 0;
        while (k < phnum) : (k += 1) {
            const ph = phoff + k * phentsize;
            if (try int(u32, b, ph) != 1) continue; // PT_LOAD
            const p_offset = try int(u64, b, ph + 8);
            const p_vaddr = try int(u64, b, ph + 16);
            const p_filesz = try int(u64, b, ph + 32);
            if (addr >= p_vaddr and addr < p_vaddr + p_filesz) break :blk addr - p_vaddr + p_offset;
        }
        return error.Truncated;
    };
    var out: std.ArrayList([]const u8) = .empty;
    for (offs.items) |o| try out.append(arena, try cstr(b, str_off + o));
    return out.items;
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

fn put(l: *std.ArrayList(u8), a: mem.Allocator, comptime T: type, v: T) !void {
    var b: [@sizeOf(T)]u8 = undefined;
    mem.writeInt(T, &b, v, .little);
    try l.appendSlice(a, &b);
}

/// An ELF64 shared object naming `libs` (DT_NEEDED), its string table
/// reached through a PT_LOAD at address 0x10000.
fn testElf(a: mem.Allocator, libs: []const []const u8) ![]u8 {
    var strtab: std.ArrayList(u8) = .empty;
    try strtab.append(a, 0);
    var offs: std.ArrayList(u64) = .empty;
    for (libs) |l| {
        try offs.append(a, strtab.items.len);
        try strtab.appendSlice(a, l);
        try strtab.append(a, 0);
    }
    const str_off: u64 = 64 + 2 * 56;
    const dyn_off: u64 = mem.alignForward(u64, str_off + strtab.items.len, 8);
    const ndyn = offs.items.len + 2;
    const total = dyn_off + ndyn * 16;
    var f: std.ArrayList(u8) = .empty;
    try f.appendSlice(a, &.{ 0x7f, 'E', 'L', 'F', 2, 1, 1, 0 });
    try f.appendNTimes(a, 0, 8);
    try put(&f, a, u16, 3); // ET_DYN
    try put(&f, a, u16, 0x3e);
    try put(&f, a, u32, 1);
    try put(&f, a, u64, 0); // entry
    try put(&f, a, u64, 64); // phoff
    try put(&f, a, u64, 0); // shoff
    try put(&f, a, u32, 0);
    try put(&f, a, u16, 64);
    try put(&f, a, u16, 56);
    try put(&f, a, u16, 2);
    try put(&f, a, u16, 64);
    try put(&f, a, u16, 0);
    try put(&f, a, u16, 0);
    for ([_][3]u64{ .{ 1, 0, 0x10000 }, .{ 2, dyn_off, 0x10000 + dyn_off } }) |ph| {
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
    try f.appendNTimes(a, 0, dyn_off - f.items.len);
    for (offs.items) |o| {
        try put(&f, a, i64, 1);
        try put(&f, a, u64, o);
    }
    try put(&f, a, i64, 5);
    try put(&f, a, u64, 0x10000 + str_off);
    try put(&f, a, i64, 0);
    try put(&f, a, u64, 0);
    return f.items;
}

const Cmd = struct { u32, []const u8 };

/// A thin x86_64 Mach-O dylib: its own id, then `cmds` (command, name).
fn testMacho(a: mem.Allocator, id: []const u8, cmds: []const Cmd) ![]u8 {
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
fn testPe(a: mem.Allocator, imports: []const []const u8, delayed: []const []const u8) ![]u8 {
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
