//! addons: which files of an installed R tree are the base's and which an
//! add-on's (runtime-capabilities RC-D4, RC-D6). One R is built per
//! platform, with everything; the add-on table (zigbuild/addons.tsv) says
//! which of its files are the graphics, translations and Tcl/Tk add-ons',
//! and every other file is the base's.
//!
//!   addons names <table>
//!   addons list  <table> <tree> --os <os> [--r-arch <arch>] [--conda] [--dirs] <name>
//!   addons check <table> <tree> --os <os> [--r-arch <arch>] [--conda]
//!
//! names: the table's add-ons, in its order, one per line.
//!
//! list: the files of <name> (an add-on, or `base`) in <tree>, one per
//! line, relative to the tree's prefix, with `/`, sorted bytewise. A link
//! is a file. With --dirs also every directory above a listed file, and
//! for `base` every directory of the tree that holds no file at all
//! unless it is inside an add-on's path: the members of an archive that
//! unpacks to the same directories the tree has.
//!
//! check: exit 1 with one line per fault unless every row of this OS
//! names at least one file of the tree and no file is named by the rows
//! of two add-ons.
//!
//! <os> is linux, macos or windows; <arch> is R's sub-architecture
//! directory (x64 on win-64; none, the default, elsewhere). With --conda
//! the tree is a conda package's or env's, and only the table's `all`
//! rows count: what a `tree` row names is there another package's (the
//! fonts, Tcl/Tk), or not at all.
//!
//! The licence records follow the files: a package block of
//! <prefix>/share/licenses/SOURCES (Windows: Library/share/licenses) whose
//! every `file:` destination and every `linked:` binary is one add-on's
//! gives that add-on the package's directory there. A tree without
//! SOURCES (a conda env) has no such rule.
//!
//! Exit 0; 1 for a fault in the table or the tree; 2 for a usage error.
//! std only; its tests run in the toolchain build's `test` step (`pixi run
//! toolchain-test`), or alone: `zig test zigbuild/tools/addons.zig`.
const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;
const Dir = Io.Dir;
const mem = std.mem;

const usage =
    \\usage: addons names <table>
    \\       addons list  <table> <tree> --os <os> [--r-arch <arch>] [--conda] [--dirs] <name>
    \\       addons check <table> <tree> --os <os> [--r-arch <arch>] [--conda]
    \\  <os>: linux, macos or windows; <arch>: x64 or none; <name>: an
    \\  add-on of the table, or base
    \\
;

pub const Os = enum { linux, macos, windows };

/// A row of the table, for one OS: its path with @RH@ and @RARCH@ filled
/// in.
pub const Row = struct { addon: []const u8, tree_only: bool, path: []const u8, line: usize };

pub const Table = struct {
    /// the add-ons' names, in the table's order
    names: []const []const u8,
    /// the rows of the OS it was read for
    rows: []const Row,
};

fn fail(comptime fmt: []const u8, args: anytype) error{Reported} {
    std.debug.print("addons: " ++ fmt ++ "\n", args);
    return error.Reported;
}

fn listHas(list: []const u8, name: []const u8) bool {
    if (mem.eql(u8, list, "*")) return true;
    var it = mem.splitScalar(u8, list, ',');
    while (it.next()) |x| if (mem.eql(u8, x, name)) return true;
    return false;
}

/// A table's `all` rows: what an add-on is in a conda package.
pub fn allRows(arena: mem.Allocator, t: Table) !Table {
    var rows: std.ArrayList(Row) = .empty;
    for (t.rows) |r| {
        if (!r.tree_only) try rows.append(arena, r);
    }
    return .{ .names = t.names, .rows = rows.items };
}

/// The table's text as rows for `os`. `r_arch` is "" or "/x64".
pub fn parseTable(arena: mem.Allocator, text: []const u8, os: Os, r_arch: []const u8) !Table {
    var names: std.ArrayList([]const u8) = .empty;
    var rows: std.ArrayList(Row) = .empty;
    const rh = if (os == .windows) "Library/lib/R" else "lib/R";
    var lines = mem.splitScalar(u8, text, '\n');
    var n: usize = 0;
    var header = false;
    while (lines.next()) |raw| {
        n += 1;
        const line = mem.trimEnd(u8, raw, "\r");
        if (line.len == 0 or line[0] == '#') continue;
        var f: [4][]const u8 = undefined;
        var count: usize = 0;
        var it = mem.splitScalar(u8, line, '\t');
        while (it.next()) |x| {
            if (count == f.len) return fail("line {d}: more than four fields", .{n});
            f[count] = x;
            count += 1;
        }
        if (count != f.len) return fail("line {d}: {d} fields, not four (addon, os, scope, path; tabs between them)", .{ n, count });
        if (!header) {
            if (!mem.eql(u8, f[0], "addon") or !mem.eql(u8, f[1], "os") or !mem.eql(u8, f[2], "scope") or !mem.eql(u8, f[3], "path"))
                return fail("line {d}: the first row is not the header (addon, os, scope, path)", .{n});
            header = true;
            continue;
        }
        if (f[0].len == 0 or mem.eql(u8, f[0], "base")) return fail("line {d}: '{s}' is no add-on's name", .{ n, f[0] });
        var os_it = mem.splitScalar(u8, f[1], ',');
        while (os_it.next()) |x| {
            if (!mem.eql(u8, x, "*") and std.meta.stringToEnum(Os, x) == null) return fail("line {d}: no OS '{s}' (linux, macos, windows or *)", .{ n, x });
        }
        const tree_only = if (mem.eql(u8, f[2], "tree")) true else if (mem.eql(u8, f[2], "all")) false else return fail("line {d}: scope '{s}' (all or tree)", .{ n, f[2] });
        if (f[3].len == 0 or f[3][0] == '/' or mem.endsWith(u8, f[3], "/") or mem.indexOf(u8, f[3], "..") != null or mem.indexOfScalar(u8, f[3], '\\') != null)
            return fail("line {d}: path '{s}' (relative to the prefix, with /, no trailing / and no ..)", .{ n, f[3] });
        var known = false;
        for (names.items) |x| {
            if (mem.eql(u8, x, f[0])) known = true;
        }
        if (!known) try names.append(arena, f[0]);
        if (!listHas(f[1], @tagName(os))) continue;
        const with_rh = try mem.replaceOwned(u8, arena, f[3], "@RH@", rh);
        const path = try mem.replaceOwned(u8, arena, with_rh, "@RARCH@", r_arch);
        if (mem.indexOfScalar(u8, path, '@') != null) return fail("line {d}: path '{s}' has a token other than @RH@ and @RARCH@", .{ n, f[3] });
        try rows.append(arena, .{ .addon = f[0], .tree_only = tree_only, .path = path, .line = n });
    }
    if (!header) return fail("no header row", .{});
    return .{ .names = names.items, .rows = rows.items };
}

/// Whether `s` matches `pat`, where * is any run of characters (also /).
pub fn glob(pat: []const u8, s: []const u8) bool {
    var p: usize = 0;
    var i: usize = 0;
    var star: ?usize = null;
    var mark: usize = 0;
    while (i < s.len) {
        if (p < pat.len and pat[p] == '*') {
            star = p;
            p += 1;
            mark = i;
        } else if (p < pat.len and pat[p] == s[i]) {
            p += 1;
            i += 1;
        } else if (star) |st| {
            p = st + 1;
            mark += 1;
            i = mark;
        } else return false;
    }
    while (p < pat.len and pat[p] == '*') p += 1;
    return p == pat.len;
}

/// Whether the row's path names `file` or a directory above it.
pub fn rowHas(row_path: []const u8, file: []const u8) bool {
    if (mem.indexOfScalar(u8, row_path, '*') == null) {
        if (!mem.startsWith(u8, file, row_path)) return false;
        return file.len == row_path.len or file[row_path.len] == '/';
    }
    if (glob(row_path, file)) return true;
    // a directory the pattern names: the pattern, then /, then anything
    var buf: [1024]u8 = undefined;
    const below = std.fmt.bufPrint(&buf, "{s}/*", .{row_path}) catch return false;
    return glob(below, file);
}

/// The add-on whose rows name `file`; null for a file of the base.
/// `clash` gets a second add-on that also names it.
pub fn addonOf(t: Table, file: []const u8, clash: ?*?[]const u8) ?[]const u8 {
    var found: ?[]const u8 = null;
    for (t.rows) |r| {
        if (!rowHas(r.path, file)) continue;
        if (found) |x| {
            if (!mem.eql(u8, x, r.addon)) {
                if (clash) |c| c.* = r.addon;
            }
        } else found = r.addon;
    }
    return found;
}

/// A package of SOURCES whose directory of licence texts is an add-on's.
pub const LicenceDir = struct { package: []const u8, addon: []const u8 };

/// The packages of a SOURCES text whose every `file:` destination and
/// every `linked:` binary is one add-on's.
pub fn licenceDirs(arena: mem.Allocator, t: Table, sources: []const u8) ![]const LicenceDir {
    var out: std.ArrayList(LicenceDir) = .empty;
    var package: ?[]const u8 = null;
    var addon: ?[]const u8 = null; // of every target so far
    var targets: usize = 0;
    var mixed = false;
    var lines = mem.splitScalar(u8, sources, '\n');
    while (true) {
        const raw = lines.next();
        const line = if (raw) |x| mem.trimEnd(u8, x, "\r") else "";
        if (raw == null or mem.startsWith(u8, line, "package: ")) {
            if (package) |p| {
                if (targets > 0 and !mixed) {
                    if (addon) |a| try out.append(arena, .{ .package = p, .addon = a });
                }
            }
            if (raw == null) break;
            package = line["package: ".len..];
            addon = null;
            targets = 0;
            mixed = false;
            continue;
        }
        const target = blk: {
            const is_file = mem.startsWith(u8, line, "file: ");
            if (!is_file and !mem.startsWith(u8, line, "linked: ")) continue;
            const arrow = mem.indexOf(u8, line, " -> ") orelse continue;
            const rest = line[arrow + 4 ..];
            // the destination, then a space and the sha256
            const end = mem.lastIndexOfScalar(u8, rest, ' ') orelse rest.len;
            break :blk rest[0..end];
        };
        const a = addonOf(t, target, null);
        if (targets == 0) {
            addon = a;
        } else if ((a == null) != (addon == null) or (a != null and !mem.eql(u8, a.?, addon.?))) {
            mixed = true;
        }
        targets += 1;
    }
    return out.items;
}

fn lessThan(_: void, a: []const u8, b: []const u8) bool {
    return mem.lessThan(u8, a, b);
}

/// A tree's files and directories, relative to its prefix, with /.
pub const Tree = struct {
    files: []const []const u8,
    dirs: []const []const u8,
    /// "share/licenses", "Library/share/licenses", or null without SOURCES
    licences: ?[]const u8,
    sources: []const u8,
};

pub fn readTree(arena: mem.Allocator, io: Io, path: []const u8) !Tree {
    var files: std.ArrayList([]const u8) = .empty;
    var dirs: std.ArrayList([]const u8) = .empty;
    var dir = Dir.cwd().openDir(io, path, .{ .iterate = true }) catch |err| return fail("cannot open the tree {s} ({t})", .{ path, err });
    defer dir.close(io);
    var w = try dir.walk(arena);
    defer w.deinit();
    while (try w.next(io)) |e| {
        const rel = try mem.replaceOwned(u8, arena, e.path, "\\", "/");
        if (e.kind == .directory) try dirs.append(arena, rel) else try files.append(arena, rel);
    }
    mem.sort([]const u8, files.items, {}, lessThan);
    mem.sort([]const u8, dirs.items, {}, lessThan);
    var licences: ?[]const u8 = null;
    var sources: []const u8 = "";
    for ([_][]const u8{ "share/licenses", "Library/share/licenses" }) |l| {
        const p = try std.fmt.allocPrint(arena, "{s}/{s}/SOURCES", .{ path, l });
        sources = Dir.cwd().readFileAlloc(io, p, arena, .limited(64 << 20)) catch continue;
        licences = l;
        break;
    }
    return .{ .files = files.items, .dirs = dirs.items, .licences = licences, .sources = sources };
}

/// Where each file of the tree goes: the table's rows, then the licence
/// rule.
pub const Split = struct {
    t: Table,
    tree: Tree,
    lic: []const LicenceDir,

    pub fn init(arena: mem.Allocator, t: Table, tree: Tree) !Split {
        return .{ .t = t, .tree = tree, .lic = if (tree.licences != null) try licenceDirs(arena, t, tree.sources) else &.{} };
    }

    /// The add-on of a file or directory of the tree; null for the base's.
    pub fn of(s: Split, file: []const u8) ?[]const u8 {
        if (addonOf(s.t, file, null)) |a| return a;
        const l = s.tree.licences orelse return null;
        if (!mem.startsWith(u8, file, l) or file.len <= l.len + 1 or file[l.len] != '/') return null;
        const rest = file[l.len + 1 ..];
        const package = rest[0 .. mem.indexOfScalar(u8, rest, '/') orelse rest.len];
        for (s.lic) |d| if (mem.eql(u8, d.package, package)) return d.addon;
        return null;
    }

    fn is(s: Split, file: []const u8, name: ?[]const u8) bool {
        const a = s.of(file);
        if (name == null) return a == null;
        return a != null and mem.eql(u8, a.?, name.?);
    }

    /// The files of `name` (null: the base), sorted; with `with_dirs` the
    /// directories above them too, and the base's empty ones.
    pub fn list(s: Split, arena: mem.Allocator, name: ?[]const u8, with_dirs: bool) ![]const []const u8 {
        var out: std.ArrayList([]const u8) = .empty;
        var seen: std.StringHashMapUnmanaged(void) = .empty;
        for (s.tree.files) |f| {
            if (!s.is(f, name)) continue;
            try out.append(arena, f);
            if (!with_dirs) continue;
            var d = f;
            while (mem.lastIndexOfScalar(u8, d, '/')) |slash| {
                d = d[0..slash];
                if ((try seen.getOrPut(arena, d)).found_existing) break;
                try out.append(arena, d);
            }
        }
        if (with_dirs and name == null) {
            // a directory with no file below it, outside every add-on
            for (s.tree.dirs) |d| {
                if (seen.contains(d) or s.of(d) != null) continue;
                var holds = false;
                for (s.tree.files) |f| {
                    if (f.len > d.len and f[d.len] == '/' and mem.startsWith(u8, f, d)) {
                        holds = true;
                        break;
                    }
                }
                if (holds) continue;
                var x = d;
                while (true) {
                    if ((try seen.getOrPut(arena, x)).found_existing) break;
                    try out.append(arena, x);
                    x = x[0 .. mem.lastIndexOfScalar(u8, x, '/') orelse break];
                }
            }
        }
        mem.sort([]const u8, out.items, {}, lessThan);
        return out.items;
    }

    /// The faults of the table against the tree, one line each.
    pub fn check(s: Split, arena: mem.Allocator) ![]const []const u8 {
        var out: std.ArrayList([]const u8) = .empty;
        for (s.t.rows) |r| {
            var any = false;
            for (s.tree.files) |f| {
                if (rowHas(r.path, f)) {
                    any = true;
                    break;
                }
            }
            if (!any) try out.append(arena, try std.fmt.allocPrint(arena, "line {d}: the tree has no file at {s} ({s})", .{ r.line, r.path, r.addon }));
        }
        for (s.tree.files) |f| {
            var clash: ?[]const u8 = null;
            const a = addonOf(s.t, f, &clash) orelse continue;
            if (clash) |c| try out.append(arena, try std.fmt.allocPrint(arena, "{s}: in two add-ons, {s} and {s}", .{ f, a, c }));
        }
        return out.items;
    }
};

pub fn main(init: std.process.Init) !u8 {
    const arena = init.arena.allocator();
    const io = init.io;
    const args = try init.minimal.args.toSlice(arena);
    return run(arena, io, args[1..]) catch |err| switch (err) {
        error.Reported => 1,
        error.Usage => {
            std.debug.print("{s}", .{usage});
            return 2;
        },
        else => |e| return e,
    };
}

fn run(arena: mem.Allocator, io: Io, args: []const []const u8) !u8 {
    if (args.len < 2) return error.Usage;
    const cmd = args[0];
    const table_text = Dir.cwd().readFileAlloc(io, args[1], arena, .limited(1 << 20)) catch |err| return fail("cannot read the table {s} ({t})", .{ args[1], err });
    var out: std.ArrayList(u8) = .empty;
    if (mem.eql(u8, cmd, "names")) {
        if (args.len != 2) return error.Usage;
        const t = try parseTable(arena, table_text, .linux, "");
        for (t.names) |n| try out.print(arena, "{s}\n", .{n});
    } else if (mem.eql(u8, cmd, "list") or mem.eql(u8, cmd, "check")) {
        var os: ?Os = null;
        var r_arch: []const u8 = "";
        var with_dirs = false;
        var conda = false;
        var pos: std.ArrayList([]const u8) = .empty;
        var i: usize = 2;
        while (i < args.len) : (i += 1) {
            const a = args[i];
            if (mem.eql(u8, a, "--os")) {
                i += 1;
                if (i == args.len) return error.Usage;
                os = std.meta.stringToEnum(Os, args[i]) orelse return error.Usage;
            } else if (mem.eql(u8, a, "--r-arch")) {
                i += 1;
                if (i == args.len) return error.Usage;
                r_arch = if (mem.eql(u8, args[i], "none") or args[i].len == 0) "" else try std.fmt.allocPrint(arena, "/{s}", .{mem.trimStart(u8, args[i], "/")});
            } else if (mem.eql(u8, a, "--dirs")) {
                with_dirs = true;
            } else if (mem.eql(u8, a, "--conda")) {
                conda = true;
            } else if (mem.startsWith(u8, a, "--")) {
                return error.Usage;
            } else try pos.append(arena, a);
        }
        const is_list = mem.eql(u8, cmd, "list");
        if (os == null or pos.items.len != @as(usize, if (is_list) 2 else 1)) return error.Usage;
        const whole = try parseTable(arena, table_text, os.?, r_arch);
        const t = if (conda) try allRows(arena, whole) else whole;
        const s = try Split.init(arena, t, try readTree(arena, io, pos.items[0]));
        if (is_list) {
            const name = pos.items[1];
            var which: ?[]const u8 = null;
            if (!mem.eql(u8, name, "base")) {
                for (t.names) |n| {
                    if (mem.eql(u8, n, name)) which = n;
                }
                if (which == null) return fail("no add-on named '{s}' in {s}", .{ name, args[1] });
            }
            for (try s.list(arena, which, with_dirs)) |f| try out.print(arena, "{s}\n", .{f});
        } else {
            if (with_dirs) return error.Usage;
            const faults = try s.check(arena);
            for (faults) |f| std.debug.print("addons: {s}\n", .{f});
            if (faults.len > 0) return 1;
        }
    } else return error.Usage;
    try writeStdout(io, out.items);
    return 0;
}

/// `bytes` to stdout. On Windows through kernel32's WriteFile, as
/// zigbuild/busybox/cygpath.zig does: an MSYS2 pipe is an overlapped
/// handle, and a write of more than the pipe takes at once (the base's
/// list is larger) comes back as STATUS_PENDING, which WriteFile waits
/// for and zig 0.17.1's std.Io takes for unreachable.
fn writeStdout(io: Io, bytes: []const u8) !void {
    if (builtin.os.tag != .windows) return Io.File.stdout().writeStreamingAll(io, bytes);
    const h = kernel32.GetStdHandle(@bitCast(@as(i32, -11))) orelse return error.NoStdout;
    var rest = bytes;
    while (rest.len > 0) {
        var n: u32 = 0;
        if (kernel32.WriteFile(h, rest.ptr, @intCast(@min(rest.len, 1 << 20)), &n, null) == 0 or n == 0) return error.WriteFailed;
        rest = rest[n..];
    }
}

const kernel32 = struct {
    const HANDLE = *anyopaque;
    extern "kernel32" fn GetStdHandle(which: u32) callconv(.winapi) ?HANDLE;
    extern "kernel32" fn WriteFile(h: HANDLE, buf: [*]const u8, n: u32, written: ?*u32, overlapped: ?*anyopaque) callconv(.winapi) i32;
};

const testing = std.testing;

const test_table =
    "# a comment\n" ++
    "addon\tos\tscope\tpath\n" ++
    "graphics\tlinux,macos\tall\t@RH@/library/grDevices/libs/cairo.so\n" ++
    "graphics\twindows\tall\t@RH@/library/grDevices/libs@RARCH@/winCairo.dll\r\n" ++
    "graphics\tlinux,macos\ttree\tfonts\n" ++
    "translations\t*\tall\t@RH@/library/translations\n" ++
    "tcltk\t*\tall\t@RH@/library/tcltk\n" ++
    "tcltk\tlinux\ttree\tlib/libtcl8.6.*\n" ++
    "tcltk\tlinux\ttree\tlib/tcl8\n";

test "the table: rows of one OS, @RH@ and @RARCH@, the names in order" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const linux = try parseTable(a, test_table, .linux, "");
    try testing.expectEqual(@as(usize, 3), linux.names.len);
    try testing.expectEqualStrings("graphics", linux.names[0]);
    try testing.expectEqualStrings("tcltk", linux.names[2]);
    try testing.expectEqual(@as(usize, 6), linux.rows.len);
    try testing.expectEqualStrings("lib/R/library/grDevices/libs/cairo.so", linux.rows[0].path);
    try testing.expect(!linux.rows[0].tree_only);
    try testing.expect(linux.rows[1].tree_only);
    // a conda package: the `all` rows only
    const conda = try allRows(a, linux);
    try testing.expectEqual(@as(usize, 3), conda.names.len);
    for (conda.rows) |r| try testing.expect(!r.tree_only);
    try testing.expect(conda.rows.len > 0 and conda.rows.len < linux.rows.len);
    const win = try parseTable(a, test_table, .windows, "/x64");
    try testing.expectEqual(@as(usize, 3), win.rows.len);
    try testing.expectEqualStrings("Library/lib/R/library/grDevices/libs/x64/winCairo.dll", win.rows[0].path);
    const arm = try parseTable(a, test_table, .windows, "");
    try testing.expectEqualStrings("Library/lib/R/library/grDevices/libs/winCairo.dll", arm.rows[0].path);
    try testing.expectError(error.Reported, parseTable(a, "addon\tos\tscope\tpath\nbase\t*\tall\tx\n", .linux, ""));
    try testing.expectError(error.Reported, parseTable(a, "addon\tos\tscope\tpath\ng\tbsd\tall\tx\n", .linux, ""));
    try testing.expectError(error.Reported, parseTable(a, "addon\tos\tscope\tpath\ng\t*\tsome\tx\n", .linux, ""));
    try testing.expectError(error.Reported, parseTable(a, "addon\tos\tscope\tpath\ng\t*\tall\t../x\n", .linux, ""));
    try testing.expectError(error.Reported, parseTable(a, "g\t*\tall\tx\n", .linux, ""));
}

test "a row names a file, or a directory and everything below it" {
    try testing.expect(rowHas("lib/tcl8", "lib/tcl8/8.6/http-2.9.8.tm"));
    try testing.expect(!rowHas("lib/tcl8", "lib/tcl8.6/init.tcl"));
    try testing.expect(rowHas("lib/tcl8", "lib/tcl8"));
    try testing.expect(rowHas("lib/libtcl8.6.*", "lib/libtcl8.6.so"));
    try testing.expect(!rowHas("lib/libtcl8.6.*", "lib/libtk8.6.so"));
    try testing.expect(rowHas("lib/tk*", "lib/tk8.6/tk.tcl"));
}

test "the split: files, directories, licences, faults" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const t = try parseTable(a, test_table, .linux, "");
    const sources =
        "package: tk\nversion: 8.6\nfile: lib/libtcl8.6.so -> lib/libtcl8.6.so 00\nfile: lib/tcl8/a.tm -> lib/tcl8/a.tm 11\n\n" ++
        "package: zig-cairo\nlinked: zig-libs/lib/libcairo.a -> lib/R/library/grDevices/libs/cairo.so 22\n\n" ++
        "package: zig-zlib\nlinked: zig-libs/lib/libz.a -> lib/R/lib/libR.so 33\nlinked: zig-libs/lib/libz.a -> lib/R/library/grDevices/libs/cairo.so 44\n\n" ++
        "package: zig\nversion: 0.17.1\n";
    const tree: Tree = .{
        .files = &.{
            "bin/R",
            "fonts/liberation/a.ttf",
            "lib/R/lib/libR.so",
            "lib/R/library/grDevices/libs/cairo.so",
            "lib/R/library/grDevices/libs/grDevices.so",
            "lib/R/library/tcltk/libs/tcltk.so",
            "lib/R/library/translations/DESCRIPTION",
            "lib/libomp.so",
            "lib/libtcl8.6.so",
            "lib/tcl8/a.tm",
            "share/licenses/SOURCES",
            "share/licenses/tk/license.terms",
            "share/licenses/zig-cairo/COPYING",
            "share/licenses/zig-zlib/LICENSE",
            "share/licenses/zig/LICENSE",
        },
        .dirs = &.{ "bin", "fonts", "fonts/liberation", "lib", "lib/R", "lib/R/site-library", "lib/R/library", "lib/R/library/tcltk", "lib/R/library/tcltk/empty", "share", "share/licenses" },
        .licences = "share/licenses",
        .sources = sources,
    };
    const s = try Split.init(a, t, tree);
    try testing.expectEqualStrings("tcltk", s.of("share/licenses/tk/license.terms").?);
    try testing.expectEqualStrings("graphics", s.of("share/licenses/zig-cairo/COPYING").?);
    try testing.expect(s.of("share/licenses/zig-zlib/LICENSE") == null);
    try testing.expect(s.of("share/licenses/zig/LICENSE") == null);
    try testing.expect(s.of("share/licenses/SOURCES") == null);
    const tcltk = try s.list(a, "tcltk", false);
    try testing.expectEqual(@as(usize, 4), tcltk.len);
    try testing.expectEqualStrings("lib/R/library/tcltk/libs/tcltk.so", tcltk[0]);
    try testing.expectEqualStrings("share/licenses/tk/license.terms", tcltk[3]);
    const graphics = try s.list(a, "graphics", true);
    try testing.expectEqualStrings("fonts", graphics[0]);
    try testing.expectEqualStrings("fonts/liberation", graphics[1]);
    try testing.expectEqualStrings("fonts/liberation/a.ttf", graphics[2]);
    try testing.expectEqualStrings("lib", graphics[3]);
    const base = try s.list(a, null, true);
    var has_site = false;
    var has_empty = false;
    for (base) |f| {
        if (mem.eql(u8, f, "lib/R/site-library")) has_site = true;
        if (mem.eql(u8, f, "lib/R/library/tcltk/empty")) has_empty = true;
        try testing.expect(s.of(f) == null or !mem.startsWith(u8, f, "lib/R/library/tcltk"));
    }
    try testing.expect(has_site);
    try testing.expect(!has_empty);
    // every file in exactly one list
    var total: usize = (try s.list(a, null, false)).len;
    for (t.names) |n| total += (try s.list(a, n, false)).len;
    try testing.expectEqual(tree.files.len, total);
    try testing.expectEqual(@as(usize, 0), (try s.check(a)).len);
    // a row with no file, and a file two add-ons name
    const bad = try parseTable(a, test_table ++ "translations\tlinux\ttree\tlib/tcl8\ngraphics\tlinux\ttree\tetc/fonts\n", .linux, "");
    const faults = try (try Split.init(a, bad, tree)).check(a);
    try testing.expectEqual(@as(usize, 2), faults.len);
    try testing.expectEqualStrings("line 11: the tree has no file at etc/fonts (graphics)", faults[0]);
    try testing.expectEqualStrings("lib/tcl8/a.tm: in two add-ons, tcltk and translations", faults[1]);
}
