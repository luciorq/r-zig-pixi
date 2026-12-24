//! fsmode: file modes for chmod, mkdir -m and install -m, and the few
//! operating-system facts the file applets share (the umask, the current
//! user, reading and setting a path's mode). std only.
//!
//! A mode text is what POSIX chmod takes:
//!
//!   * octal, `0` to `7777` (`755`, `0644`, `4755`, `00755`); or
//!   * symbolic, comma-separated clauses `[ugoa]*` then one or more
//!     `op perms`: op is `+`, `-` or `=`; perms are any of `rwxXst`, or
//!     exactly one of `u` `g` `o` (copy that class's permissions). A
//!     clause may be bare (`+`, `u=`): it changes nothing (`=` clears).
//!
//! Meaning, as GNU chmod gives it (the observable behaviour):
//!   * With no who letters the clause is `a`, but the permission bits
//!     (not s and t) are held back by the umask: `+w` under umask 022
//!     adds the owner's write bit only; `=r` sets every r and clears the
//!     rest. With who letters the umask is not looked at.
//!   * `s` is the set-user-ID bit for `u` and the set-group-ID bit for
//!     `g`; `t` is the sticky bit and belongs to `o`: `u+t` does nothing,
//!     `o+t` and `a+t` set it. `X` is `x` when the file is a directory or
//!     already has an execute bit in its mode before the whole text.
//!   * `=` clears every bit its who letters own (rwx, and s for u and g,
//!     t for o) and then sets the named ones. On a directory it does not
//!     clear set-user-ID and set-group-ID, and a numeric mode of at most
//!     four digits does not clear them either (it can set them); `+`/`-`
//!     with `s` set and clear them on directories as on files, and a
//!     numeric mode of five or more digits (`00755`) is exact.
//!   * The clauses are applied left to right, a copy (`g=u`) reading the
//!     mode as the clauses before it left it.
//!
//! On Windows a mode is only the read-only attribute: it is read as 0444
//! or 0666 (0555 or 0777 for a directory) and set from the owner's write
//! bit (directories: nothing is set).
//!
//! THE .exe RULE (Windows only; `exeFile`, `exePath`, `programName`, `isImage`; the
//! tests are testdata/exe_win.cases and exe_win.zig). A program built as `-o prog` is the
//! file `prog.exe`, and MSYS2's tools find it by the name `prog` (unrtf's Makevars: `cc
//! -o unrtf ...; cp -f unrtf ../inst/bin/`). What kref (Git for Windows' MSYS2 tools on a
//! real machine) showed, and what the applets do through these functions:
//!   * a path that names nothing, while the path with `.exe` added names a file that is
//!     not a directory, is that file, for every tool that reads, tests, copies, moves,
//!     links, removes or changes it (`test -f prog`, `cat prog`, `chmod +x prog`, `rm
//!     prog`, `touch prog`, `sort -o prog`, `> prog`, `. prog`): `exeFile`. A path that
//!     names something (a directory `prog` hides `prog.exe`), one that ends in a
//!     separator, `.` or `..`, `prog.exe.exe` and `prog.` are as they are. A tool that
//!     prints the name prints it as given (`ls prog`, `find prog`, `stat -c %n prog`).
//!   * the copy of such a source gets `.exe` too (`cp prog d/` is `d/prog.exe`, `cp prog
//!     c` is `c.exe`, `cp prog d/x.txt` is `d/x.txt.exe`; `cp prog.exe c` is `c`; install
//!     as cp); a destination `c` that names nothing while `c.exe` is a file is `c.exe`.
//!   * a move or a hard link of a real program (a file the system can load: GetBinaryType
//!     says 32 or 64 bit, so not a file that only starts with "MZ") gets `.exe` in the new
//!     name (`mv prog x` is `x.exe`, `ln prog l` and `ln prog.exe l` are `l.exe`); into a
//!     directory `mv` keeps the file's own name. `mv prog.exe prog` takes the `.exe` off.
//!   * not covered: mkdir, rmdir (a directory `prog` is made beside `prog.exe`), a
//!     symbolic link, which, glob patterns and `find -name` (they see the names that
//!     are there), `sed -i prog` (reads `prog.exe` and writes a new file `prog`, as MSYS2).
//! Paths past MAX_PATH: std opens files by NT paths and has no limit; the calls of
//! kernel32 here (attributes, times, hard links) take the `\\?\` form of a long path
//! (`winPathW`), as MSYS2 and the project's busybox (patch 0004) do. The one limit left is
//! that Windows starts no program in a directory of 260 characters or more; the shell
//! and the applets work there (`cd` is the shell's own, no chdir).
const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;
const Allocator = std.mem.Allocator;
const applet = @import("applet.zig");

pub const is_windows = builtin.os.tag == .windows;

pub const ParseError = error{InvalidMode} || Allocator.Error;

pub const Op = enum { add, sub, set };

pub const Perm = union(enum) {
    /// rwx as the bits 4 2 1, and the letters s, t, X.
    bits: struct { rwx: u3 = 0, s: bool = false, t: bool = false, big_x: bool = false },
    /// u, g or o: the permissions that class has now.
    copy: u8,
};

pub const Action = struct { op: Op, perm: Perm };

/// `who` has the bits 1 (u), 2 (g), 4 (o); 0 is "no who letters given".
pub const Clause = struct { who: u3, actions: []const Action };

pub const Spec = union(enum) {
    numeric: struct { value: u32, digits: usize },
    symbolic: []const Clause,
};

fn whoBit(c: u8) u3 {
    return switch (c) {
        'u' => 1,
        'g' => 2,
        'o' => 4,
        'a' => 7,
        else => 0,
    };
}

/// The mode text `text` as a Spec (error.InvalidMode when it is not one).
pub fn parse(arena: Allocator, text: []const u8) ParseError!Spec {
    if (text.len == 0) return error.InvalidMode;
    if (std.ascii.isDigit(text[0])) {
        var v: u32 = 0;
        for (text) |c| {
            if (c < '0' or c > '7') return error.InvalidMode;
            v = v * 8 + (c - '0');
            if (v > 0o7777) return error.InvalidMode;
        }
        return .{ .numeric = .{ .value = v, .digits = text.len } };
    }
    var clauses: std.ArrayList(Clause) = .empty;
    var parts = std.mem.splitScalar(u8, text, ',');
    while (parts.next()) |part| {
        if (part.len == 0) return error.InvalidMode;
        var i: usize = 0;
        var who: u3 = 0;
        while (i < part.len and whoBit(part[i]) != 0) : (i += 1) who |= whoBit(part[i]);
        var actions: std.ArrayList(Action) = .empty;
        while (i < part.len) {
            const op: Op = switch (part[i]) {
                '+' => .add,
                '-' => .sub,
                '=' => .set,
                else => return error.InvalidMode,
            };
            i += 1;
            if (i < part.len and (part[i] == 'u' or part[i] == 'g' or part[i] == 'o')) {
                const l = part[i];
                i += 1;
                if (i < part.len and part[i] != '+' and part[i] != '-' and part[i] != '=') return error.InvalidMode;
                try actions.append(arena, .{ .op = op, .perm = .{ .copy = l } });
                continue;
            }
            var b: @FieldType(Perm, "bits") = .{};
            while (i < part.len) : (i += 1) switch (part[i]) {
                'r' => b.rwx |= 4,
                'w' => b.rwx |= 2,
                'x' => b.rwx |= 1,
                'X' => b.big_x = true,
                's' => b.s = true,
                't' => b.t = true,
                else => break,
            };
            try actions.append(arena, .{ .op = op, .perm = .{ .bits = b } });
        }
        if (actions.items.len == 0) return error.InvalidMode;
        try clauses.append(arena, .{ .who = who, .actions = actions.items });
    }
    return .{ .symbolic = clauses.items };
}

fn spread(r: u32, who: u3) u32 {
    var v: u32 = 0;
    if (who & 1 != 0) v |= r << 6;
    if (who & 2 != 0) v |= r << 3;
    if (who & 4 != 0) v |= r;
    return v;
}

fn affectedBits(who: u3) u32 {
    var v: u32 = 0;
    if (who & 1 != 0) v |= 0o4700;
    if (who & 2 != 0) v |= 0o2070;
    if (who & 4 != 0) v |= 0o1007;
    return v;
}

/// The mode `spec` makes of `old` (its low 12 bits). `is_dir` tells the
/// rules for directories; `mask` (the umask) is held back from clauses with no who.
pub fn apply(spec: Spec, old_mode: u32, is_dir: bool, mask: u32) u32 {
    const old = old_mode & 0o7777;
    switch (spec) {
        .numeric => |n| {
            var m = n.value;
            if (is_dir and n.digits < 5) m |= old & 0o6000;
            return m;
        },
        .symbolic => |clauses| {
            var new = old;
            for (clauses) |c| {
                const given = c.who != 0;
                const who: u3 = if (given) c.who else 7;
                for (c.actions) |a| {
                    var value: u32 = 0;
                    switch (a.perm) {
                        .copy => |l| {
                            const shift: u5 = switch (l) {
                                'u' => 6,
                                'g' => 3,
                                else => 0,
                            };
                            value = spread((new >> shift) & 7, who);
                        },
                        .bits => |b| {
                            var r: u32 = b.rwx;
                            if (b.big_x and (is_dir or old & 0o111 != 0)) r |= 1;
                            value = spread(r, who);
                            if (b.s and who & 1 != 0) value |= 0o4000;
                            if (b.s and who & 2 != 0) value |= 0o2000;
                            if (b.t and who & 4 != 0) value |= 0o1000;
                        },
                    }
                    if (!given) value &= ~(mask & 0o777);
                    switch (a.op) {
                        .add => new |= value,
                        .sub => new &= ~value,
                        .set => {
                            var clear = affectedBits(who);
                            if (is_dir) clear &= ~@as(u32, 0o6000);
                            new = (new & ~clear) | value;
                        },
                    }
                }
            }
            return new & 0o7777;
        },
    }
}

/// `rwxr-xr-x` style text of a mode's low 12 bits, as ls shows it (s S t T).
pub fn symbolic(mode: u32) [9]u8 {
    var out: [9]u8 = "---------".*;
    const letters = "rwxrwxrwx";
    for (0..9) |i| {
        if (mode & (@as(u32, 0o400) >> @intCast(i)) != 0) out[i] = letters[i];
    }
    if (mode & 0o4000 != 0) out[2] = if (mode & 0o100 != 0) 's' else 'S';
    if (mode & 0o2000 != 0) out[5] = if (mode & 0o010 != 0) 's' else 'S';
    if (mode & 0o1000 != 0) out[8] = if (mode & 0o001 != 0) 't' else 'T';
    return out;
}

// ---------------------------------------------------------------------
// the operating system

/// Where the OS has no umask (Windows) the mask is a number of ours: 022 at the
/// start, changed by setUmask, and used by chmod's symbolic modes and the shell's
/// `umask` as on unix (files have no modes there beyond the read-only attribute).
var plain_umask: u32 = 0o022;

/// The process's umask (a number of our own on Windows, 0 where there is none else).
pub fn umask() u32 {
    if (is_windows) return plain_umask;
    if (builtin.link_libc and !is_windows and builtin.os.tag != .wasi) {
        const old = std.c.umask(0);
        _ = std.c.umask(old);
        return @intCast(old);
    }
    if (builtin.os.tag == .linux) {
        const old = std.os.linux.syscall1(.umask, 0);
        _ = std.os.linux.syscall1(.umask, old);
        return @intCast(old & 0o777);
    }
    return 0;
}

/// Sets the process's umask and returns the old one (tests only: the vector
/// runs of fsvec.zig need a known mask; the shell's `umask`). On Windows the
/// number of ours; 0 where there is none else.
pub fn setUmask(mask: u32) u32 {
    if (is_windows) {
        const old = plain_umask;
        plain_umask = mask & 0o777;
        return old;
    }
    if (builtin.link_libc and !is_windows and builtin.os.tag != .wasi) {
        return @intCast(std.c.umask(@intCast(mask)));
    }
    if (builtin.os.tag == .linux) return @intCast(std.os.linux.syscall1(.umask, mask) & 0o777);
    return 0;
}

/// The account databases of macOS live in Directory Services, not only in
/// /etc/passwd and /etc/group (the user running a test is in neither): the
/// four lookups below ask the C library there, and answer null on every
/// other OS (which read the files).
const dir_services = builtin.os.tag == .macos and builtin.link_libc;

pub fn osUserName(arena: Allocator, uid: u32) ?[]const u8 {
    if (!dir_services) return null;
    const pw = std.c.getpwuid(@intCast(uid)) orelse return null;
    return arena.dupe(u8, std.mem.span(pw.name orelse return null)) catch null;
}

pub fn osGroupName(arena: Allocator, gid: u32) ?[]const u8 {
    if (!dir_services) return null;
    const gr = std.c.getgrgid(@intCast(gid)) orelse return null;
    return arena.dupe(u8, std.mem.span(gr.name orelse return null)) catch null;
}

pub fn osUserId(arena: Allocator, name: []const u8) ?u32 {
    if (!dir_services) return null;
    const z = arena.dupeSentinel(u8, name, 0) catch return null;
    const pw = std.c.getpwnam(z) orelse return null;
    return @intCast(pw.uid);
}

pub fn osGroupId(arena: Allocator, name: []const u8) ?u32 {
    if (!dir_services) return null;
    const z = arena.dupeSentinel(u8, name, 0) catch return null;
    const gr = std.c.getgrnam(z) orelse return null;
    return @intCast(gr.gid);
}

/// The home directory of the user `name`.
pub fn osHome(arena: Allocator, name: []const u8) ?[]const u8 {
    if (!dir_services) return null;
    const z = arena.dupeSentinel(u8, name, 0) catch return null;
    const pw = std.c.getpwnam(z) orelse return null;
    return arena.dupe(u8, std.mem.span(pw.dir orelse return null)) catch null;
}

/// The effective user and group ids, null where there are none.
pub fn euid() ?u32 {
    if (is_windows or builtin.os.tag == .wasi) return null;
    if (builtin.link_libc) return @intCast(std.c.geteuid());
    if (builtin.os.tag == .linux) return @intCast(std.os.linux.geteuid());
    return null;
}

pub fn egid() ?u32 {
    if (is_windows or builtin.os.tag == .wasi) return null;
    if (builtin.link_libc) return @intCast(std.c.getegid());
    if (builtin.os.tag == .linux) return @intCast(std.os.linux.getegid());
    return null;
}

/// Whether `name` names the current user: a number equal to the user id,
/// the name in USER, LOGNAME or USERNAME, or `root` for user id 0.
pub fn isCurrentUser(ctx: *applet.Ctx, name: []const u8) bool {
    if (name.len == 0) return false;
    if (std.fmt.parseInt(u32, name, 10)) |n| return if (euid()) |e| e == n else false else |_| {}
    for ([_][]const u8{ "USER", "LOGNAME", "USERNAME" }) |k| {
        if (ctx.env.get(k)) |v| if (std.mem.eql(u8, v, name)) return true;
    }
    if (euid()) |e| if (e == 0 and std.mem.eql(u8, name, "root")) return true;
    return false;
}

/// Whether `name` names the current group: a number equal to the group id,
/// or a name that `isCurrentUser` accepts (a user's own group usually has
/// the user's name), or `root` for group id 0.
pub fn isCurrentGroup(ctx: *applet.Ctx, name: []const u8) bool {
    if (name.len == 0) return false;
    if (std.fmt.parseInt(u32, name, 10)) |n| return if (egid()) |e| e == n else false else |_| {}
    if (isCurrentUser(ctx, name)) return true;
    if (egid()) |e| if (e == 0 and std.mem.eql(u8, name, "root")) return true;
    return false;
}

/// `dir` and `name` as one path, the way a shell glob or `find` shows it: no
/// separator doubled, and the separator is `/`, on Windows too and whatever
/// `dir` is written with (`cp -v g 'd\e'` says `'d\e/g'`, as MSYS2's tools and
/// busybox for Windows do). std's join would write the native separator, `\`
/// on Windows, which the cases (recorded on linux) and scripts do not expect:
/// what a tool prints reaches a shell again, where `\` quotes.
pub fn joinPath(arena: Allocator, dir: []const u8, name: []const u8) Allocator.Error![]u8 {
    if (dir.len == 0) return arena.dupe(u8, name);
    const last = dir[dir.len - 1];
    const sep: []const u8 = if (last == '/' or (is_windows and (last == '\\' or (last == ':' and dir.len == 2)))) "" else "/";
    return std.mem.concat(arena, u8, &.{ dir, sep, name });
}

/// std's permissions value for a unix mode (on Windows: read-only when the
/// owner's write bit is missing, else the default).
pub fn perms(mode: u32) Io.File.Permissions {
    if (is_windows) return @fromBackingInt(if (mode & 0o200 == 0) 1 else 0); // setReadOnly does not compile in std 0.17.1
    return .fromMode(@intCast(mode));
}

/// A stat's mode, low 12 bits. Not for Windows: std's Windows stat does not
/// read the attributes (its permissions are always the default), so there
/// `modeAt` is the one to use; this gives the default mode.
pub fn modeOf(st: Io.File.Stat) u32 {
    if (is_windows) return if (st.kind == .directory) 0o777 else 0o666;
    return @intCast(st.permissions.toMode() & 0o7777);
}

/// A path for kernel32's `...W` calls, which take MAX_PATH (260) characters only
/// unless the path starts with `\\?\` (std's own file calls use NT paths and have no
/// such limit): an absolute path of 240 characters or more gets the prefix, `\\?\UNC\`
/// for `\\server\share`. Shorter paths, and ones that have it, go as they are. This is what
/// MSYS2 and the project's busybox did (patch 0004): `rm -Rf` of a cargo target directory,
/// `chmod`, `touch`, `ln` on a path past MAX_PATH all work; `cd` is the one limit left.
pub fn winPathW(arena: Allocator, abs: []const u8) ![:0]u16 {
    if (abs.len < 240 or std.mem.startsWith(u8, abs, "\\\\?\\")) return std.unicode.wtf8ToWtf16LeAllocZ(arena, abs);
    const text = if (std.mem.startsWith(u8, abs, "\\\\"))
        try std.mem.concat(arena, u8, &.{ "\\\\?\\UNC\\", abs[2..] })
    else
        try std.mem.concat(arena, u8, &.{ "\\\\?\\", abs });
    return std.unicode.wtf8ToWtf16LeAllocZ(arena, text);
}

/// The file attributes of `path` (Windows only); GetFileAttributesW on the
/// absolute path, so a path with `/` or `\` and a drive all work.
pub fn winAttrs(io: Io, arena: Allocator, dir: Io.Dir, path: []const u8) !u32 {
    if (path.len == 0) return error.FileNotFound;
    const abs = try dir.realPathFileAlloc(io, path, arena);
    const w = try winPathW(arena, abs);
    const a = win.GetFileAttributesW(w.ptr);
    if (a == 0xFFFFFFFF) return switch (std.os.windows.GetLastError()) {
        .FILE_NOT_FOUND, .PATH_NOT_FOUND => error.FileNotFound,
        else => error.AccessDenied,
    };
    return a;
}

/// Whether the file can be written: access(2) with W_OK on unix; on Windows a
/// file that exists and has no read-only attribute (std's access only looks for
/// the file there); a directory always can.
pub fn canWrite(io: Io, arena: Allocator, dir: Io.Dir, path: []const u8) bool {
    if (path.len == 0) return false;
    if (!is_windows) {
        access(io, dir, path, .{ .write = true }) catch return false;
        return true;
    }
    const a = winAttrs(io, arena, dir, path) catch return false;
    return a & 1 == 0 or a & 0x10 != 0;
}

/// "Executable" on Windows (test -x, find -executable): a directory, a file whose
/// name ends in an extension of PATHEXT (.COM;.EXE;.BAT;.CMD when unset) or a file
/// that starts with "#!". `path` is relative to `ctx.cwd`.
pub fn winExecutable(ctx: *applet.Ctx, path: []const u8) bool {
    if (path.len == 0 or std.mem.eql(u8, path, "/dev/null")) return false;
    const s = ctx.cwd.statFile(ctx.io, path, .{}) catch return false;
    if (s.kind == .directory) return true;
    if (s.kind != .file) return false;
    const ext = std.fs.path.extension(path);
    if (ext.len > 0) {
        var it = std.mem.tokenizeScalar(u8, ctx.env.get("PATHEXT") orelse ".COM;.EXE;.BAT;.CMD", ';');
        while (it.next()) |e| if (std.ascii.eqlIgnoreCase(ext, e)) return true;
    }
    const fh = ctx.cwd.openFile(ctx.io, path, .{}) catch return false;
    defer fh.close(ctx.io);
    var buf: [2]u8 = undefined;
    const n = fh.readPositionalAll(ctx.io, &buf, 0) catch return false;
    return n == 2 and std.mem.eql(u8, &buf, "#!");
}

/// What `exeFile` found: the path to hand to the system, and whether it is the
/// operand with `.exe` added.
pub const Resolved = struct { path: []const u8, added: bool = false };

/// Whether a name ends in `.exe`, in any case, and has something before it.
pub fn hasExe(name: []const u8) bool {
    return name.len > 4 and std.ascii.eqlIgnoreCase(name[name.len - 4 ..], ".exe");
}

/// The name with `.exe` added unless it ends in it (MSYS2's cp, mv, install and
/// ln give a copy of a program the name the program has: `cp prog d/new` makes
/// `d/new.exe`).
pub fn withExe(arena: Allocator, name: []const u8) Allocator.Error![]const u8 {
    if (hasExe(name)) return name;
    return std.mem.concat(arena, u8, &.{ name, ".exe" });
}

/// Windows: a name the system refuses outright, a wildcard (`*`, `?`, and
/// `<`, `>`, `"`, the DOS ones), `|` or a control character, past a `\\?\`,
/// `\\.\` or `\??\` prefix. zig's std answers BadPathName for it from an
/// open or a stat, but its access (NtQueryAttributesFile) takes the status
/// for a caller's bug and panics: `access` refuses the name first.
pub fn winBadName(path: []const u8) bool {
    if (!is_windows) return false;
    const rest = if (path.len >= 4 and (std.mem.startsWith(u8, path, "\\\\?\\") or std.mem.startsWith(u8, path, "\\\\.\\") or std.mem.startsWith(u8, path, "\\??\\"))) path[4..] else path;
    for (rest) |c| switch (c) {
        0...31, '<', '>', '"', '|', '?', '*' => return true,
        else => {},
    };
    return false;
}

/// `Io.Dir.access`, with a name Windows refuses answered as BadPathName
/// (`winBadName`) instead of std's panic. Every applet's access goes here.
pub fn access(io: Io, dir: Io.Dir, path: []const u8, options: Io.Dir.AccessOptions) Io.Dir.AccessError!void {
    if (winBadName(path)) return error.BadPathName;
    return dir.access(io, path, options);
}

/// THE .exe RULE, in one place. On Windows under MSYS2 a program built as
/// `-o prog` is the file `prog.exe`, and every tool of MSYS2 finds it by the name
/// `prog` (`test -f prog`, `cp prog d/`, `cat prog`, `rm prog`, `chmod +x prog`,
/// `ls prog`, `> prog`). So: when `path` names nothing and `path` with `.exe` added
/// names something that is not a directory, the path to use is that one (`added`
/// says so). A path that names something (a file or a directory: a directory `prog`
/// hides `prog.exe`), a path that ends in a separator, `.`, `..` or the NUL device,
/// and an empty path are returned as they are. Tools that only print a name print
/// the operand, not this path. Elsewhere (linux, macOS) the argument comes back:
/// `prog` never means `prog.exe` there. `dir` is the directory the path is
/// relative to.
pub fn exeFile(io: Io, arena: Allocator, dir: Io.Dir, path: []const u8) Resolved {
    if (!is_windows or path.len == 0) return .{ .path = path };
    if (std.fs.path.isSep(path[path.len - 1])) return .{ .path = path };
    const base = std.fs.path.basename(path);
    if (base.len == 0 or std.mem.eql(u8, base, ".") or std.mem.eql(u8, base, "..") or std.mem.startsWith(u8, path, "\\\\.\\")) return .{ .path = path };
    // anything but "not there" (access denied, a bad name, not a directory) is the caller's to report
    if (access(io, dir, path, .{})) |_| return .{ .path = path } else |e| if (e != error.FileNotFound) return .{ .path = path };
    const cand = std.mem.concat(arena, u8, &.{ path, ".exe" }) catch return .{ .path = path };
    const st = dir.statFile(io, cand, .{}) catch return .{ .path = path };
    if (st.kind == .directory) return .{ .path = path };
    return .{ .path = cand, .added = true };
}

/// `exeFile`'s path only.
pub fn exePath(io: Io, arena: Allocator, dir: Io.Dir, path: []const u8) []const u8 {
    return exeFile(io, arena, dir, path).path;
}

/// The name for a new file that is made from a program (a file the system can
/// load, `isImage`) by a link or a move: MSYS2 gives it `.exe` when it has none.
/// Anything else, and any other system, gets the name as it is.
pub fn programName(io: Io, arena: Allocator, dir: Io.Dir, program: []const u8, new: []const u8) []const u8 {
    if (!is_windows or new.len == 0 or hasExe(new) or std.fs.path.isSep(new[new.len - 1])) return new;
    if (!isImage(io, arena, dir, program)) return new;
    return withExe(arena, new) catch new;
}

/// Whether the file is a program the system can load (a real PE image, not a
/// file that only has the name): MSYS2's mv and ln give the new name `.exe` only
/// for one. Windows only; false elsewhere.
pub fn isImage(io: Io, arena: Allocator, dir: Io.Dir, path: []const u8) bool {
    if (!is_windows or path.len == 0) return false;
    const abs = dir.realPathFileAlloc(io, path, arena) catch return false;
    const w = winPathW(arena, abs) catch return false;
    // a file that only starts with "MZ" is a "DOS binary" to GetBinaryType: not a program here
    var kind: u32 = 0xff;
    if (win.GetBinaryTypeW(w.ptr, &kind) == 0) return false;
    return kind == 0 or kind == 6; // SCS_32BIT_BINARY, SCS_64BIT_BINARY
}

/// The mode of `path`, whose stat is `st`: `modeOf`, and on Windows the
/// read-only attribute read from the file (0444 or 0666; 0555 or 0777 for a
/// directory).
pub fn modeAt(io: Io, arena: Allocator, dir: Io.Dir, path: []const u8, st: Io.File.Stat) u32 {
    if (!is_windows) return modeOf(st);
    const ro = if (winAttrs(io, arena, dir, path)) |a| a & 1 != 0 else |_| false;
    if (st.kind == .directory) return if (ro) 0o555 else 0o777;
    return if (ro) 0o444 else 0o666;
}

const win = if (is_windows) struct {
    extern "kernel32" fn GetFileAttributesW(lpFileName: [*:0]const u16) callconv(.winapi) u32;
    extern "kernel32" fn SetFileAttributesW(lpFileName: [*:0]const u16, dwFileAttributes: u32) callconv(.winapi) i32;
    extern "kernel32" fn CreateFileW(lpFileName: [*:0]const u16, dwDesiredAccess: u32, dwShareMode: u32, lpSecurityAttributes: ?*anyopaque, dwCreationDisposition: u32, dwFlagsAndAttributes: u32, hTemplateFile: ?std.os.windows.HANDLE) callconv(.winapi) std.os.windows.HANDLE;
    extern "kernel32" fn GetSystemTimeAsFileTime(out: *[2]u32) callconv(.winapi) void;
    extern "kernel32" fn GetBinaryTypeW(lpApplicationName: [*:0]const u16, lpBinaryType: *u32) callconv(.winapi) i32;
    extern "kernel32" fn CreateHardLinkW(lpFileName: [*:0]const u16, lpExistingFileName: [*:0]const u16, lpSecurityAttributes: ?*anyopaque) callconv(.winapi) i32;
} else struct {};

/// A hard link `link` to `target` (both relative to `ctx.cwd`). Unix: link(2)
/// (`follow` says whether a symbolic link `target` is followed). Windows: std
/// 0.17.1 has no hard links there, so this is CreateHardLinkW on absolute
/// paths (NTFS only; a symbolic link target is linked through, `follow` is
/// ignored). The errors are the ones `Dir.hardLink` gives.
pub fn hardLink(ctx: *applet.Ctx, target: []const u8, link: []const u8, follow: bool) !void {
    if (!is_windows) return ctx.cwd.hardLink(target, ctx.cwd, link, ctx.io, .{ .follow_symlinks = follow });
    // the Windows calls take "" as the directory itself and drop a trailing separator
    if (target.len == 0 or link.len == 0) return error.FileNotFound;
    if (std.fs.path.isSep(link[link.len - 1])) return error.NotDir;
    const t_abs = try ctx.cwd.realPathFileAlloc(ctx.io, target, ctx.arena);
    const dir_abs = try ctx.cwd.realPathFileAlloc(ctx.io, std.fs.path.dirname(link) orelse ".", ctx.arena);
    const l_abs = try std.fs.path.join(ctx.arena, &.{ dir_abs, std.fs.path.basename(link) });
    const tw = try winPathW(ctx.arena, t_abs);
    const lw = try winPathW(ctx.arena, l_abs);
    if (win.CreateHardLinkW(lw.ptr, tw.ptr, null) != 0) return;
    return switch (std.os.windows.GetLastError()) {
        .ALREADY_EXISTS, .FILE_EXISTS => error.PathAlreadyExists,
        .FILE_NOT_FOUND, .PATH_NOT_FOUND => error.FileNotFound,
        .ACCESS_DENIED => error.AccessDenied,
        .NOT_SAME_DEVICE => error.CrossDevice,
        .TOO_MANY_LINKS => error.LinkQuotaExceeded,
        else => error.Unexpected,
    };
}

/// Windows: the times of a file or directory, through a handle opened for
/// writing attributes with the backup-semantics flag (std opens a file for
/// writing data only: a read-only file or a directory would be refused).
fn setWinTimes(io: Io, arena: Allocator, dir: Io.Dir, path: []const u8, atime: Io.File.SetTimestamp, mtime: Io.File.SetTimestamp) !void {
    if (path.len == 0) return error.FileNotFound;
    const abs = try dir.realPathFileAlloc(io, path, arena);
    const w = try winPathW(arena, abs);
    // FILE_WRITE_ATTRIBUTES, share all, OPEN_EXISTING, FILE_FLAG_BACKUP_SEMANTICS
    const h = win.CreateFileW(w.ptr, 0x100, 7, null, 3, 0x02000000, null);
    if (h == std.os.windows.INVALID_HANDLE_VALUE) return switch (std.os.windows.GetLastError()) {
        .FILE_NOT_FOUND, .PATH_NOT_FOUND => error.FileNotFound,
        else => error.AccessDenied,
    };
    const f: Io.File = .{ .handle = h, .flags = .{ .nonblocking = false } };
    defer f.close(io);
    // "now" is the time the file system itself stamps with, which ticks every
    // 1 to 15 ms: std's precise clock would give a file touched just before
    // another one is written a time after it (`touch a; cc -o b` and make)
    var ft: [2]u32 = undefined;
    win.GetSystemTimeAsFileTime(&ft);
    const coarse: Io.File.SetTimestamp = .{ .new = std.os.windows.fromSysTime(@bitCast((@as(u64, ft[1]) << 32) | ft[0])) };
    try f.setTimestamps(io, .{
        .access_timestamp = if (atime == .now) coarse else atime,
        .modify_timestamp = if (mtime == .now) coarse else mtime,
    });
}

/// Sets the mode of `path` (relative to `ctx.cwd`). Unix: chmod. Windows:
/// the read-only attribute of a file from the owner's write bit; a
/// directory is left alone.
pub fn setMode(ctx: *applet.Ctx, path: []const u8, mode: u32) !void {
    return setModeAt(ctx.io, ctx.arena, ctx.cwd, path, mode);
}

/// `setMode` on a directory handle. std 0.17.1's own `setFilePermissions`
/// and `setPermissions` panic on Windows ("TODO implement"), so nothing
/// here (or in a test) calls them.
pub fn setModeAt(io: Io, arena: Allocator, dir: Io.Dir, path: []const u8, mode: u32) !void {
    if (is_windows) {
        const st = try dir.statFile(io, path, .{});
        if (st.kind == .directory) return;
        const have = try winAttrs(io, arena, dir, path);
        const want_ro = mode & 0o200 == 0;
        if ((have & 1 != 0) == want_ro) return;
        var next: u32 = if (want_ro) have | 1 else have & ~@as(u32, 1);
        if (next == 0) next = 0x80; // FILE_ATTRIBUTE_NORMAL
        const abs = try dir.realPathFileAlloc(io, path, arena);
        const w = try winPathW(arena, abs);
        if (win.SetFileAttributesW(w.ptr, next) == 0) return error.AccessDenied;
        return;
    }
    try dir.setFilePermissions(io, path, perms(mode), .{});
}

/// `setModeAt` with a scratch allocator of its own, for tests.
pub fn setPermsAt(io: Io, dir: Io.Dir, path: []const u8, mode: u32) !void {
    var buf: [16384]u8 = undefined;
    var fba: std.heap.FixedBufferAllocator = .init(&buf);
    return setModeAt(io, fba.allocator(), dir, path, mode);
}

/// Sets the access and modification times of `path` (a `File.SetTimestamp`
/// each: unchanged, now, or a time). Windows: through a handle opened for
/// writing attributes (std 0.17.1 has no path-level call there); `follow`
/// is then ignored.
pub fn setTimes(ctx: *applet.Ctx, path: []const u8, atime: Io.File.SetTimestamp, mtime: Io.File.SetTimestamp, follow: bool) !void {
    if (is_windows) return setWinTimes(ctx.io, ctx.arena, ctx.cwd, path, atime, mtime);
    try ctx.cwd.setTimestamps(ctx.io, path, .{ .follow_symlinks = follow, .access_timestamp = atime, .modify_timestamp = mtime });
}

/// `setTimes` on a directory handle, for tests and code with no context.
pub fn setTimesAt(io: Io, arena: Allocator, dir: Io.Dir, path: []const u8, atime: Io.File.SetTimestamp, mtime: Io.File.SetTimestamp) !void {
    if (is_windows) return setWinTimes(io, arena, dir, path, atime, mtime);
    try dir.setTimestamps(io, path, .{ .access_timestamp = atime, .modify_timestamp = mtime });
}

// ---------------------------------------------------------------------
// tests

const testing = std.testing;

fn modeOfText(text: []const u8, old: u32, is_dir: bool, um: u32) !u32 {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    return apply(try parse(arena_state.allocator(), text), old, is_dir, um);
}

fn expectMode(text: []const u8, old: u32, is_dir: bool, um: u32, want: u32) !void {
    const got = try modeOfText(text, old, is_dir, um);
    if (got != want) {
        std.debug.print("mode '{s}' from {o} dir={} umask {o}: want {o}, got {o}\n", .{ text, old, is_dir, um, want, got });
        return error.TestUnexpectedResult;
    }
}

test "numeric modes" {
    try expectMode("755", 0o640, false, 0o022, 0o755);
    try expectMode("0644", 0o777, false, 0o022, 0o644);
    try expectMode("4755", 0o640, false, 0o022, 0o4755);
    try expectMode("7777", 0, false, 0, 0o7777);
    try expectMode("0", 0o6755, false, 0o022, 0);
    try expectMode("00755", 0o640, false, 0o022, 0o755);
    // directories keep set-user-ID and set-group-ID unless five digits
    try expectMode("755", 0o6755, true, 0o022, 0o6755);
    try expectMode("0755", 0o7755, true, 0o022, 0o6755);
    try expectMode("00755", 0o6755, true, 0o022, 0o755);
    try expectMode("4000", 0o2755, true, 0o022, 0o6000);
    try expectMode("0", 0o6755, true, 0o022, 0o6000);
    try expectMode("1000", 0o755, true, 0o022, 0o1000);
    try expectMode("0755", 0o1755, true, 0o022, 0o755);
}

test "numeric modes that are not modes" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    for ([_][]const u8{ "", "8", "9", "07x", "17777", "0x7", "7778" }) |t| {
        try testing.expectError(error.InvalidMode, parse(arena_state.allocator(), t));
    }
}

test "symbolic modes that are not modes" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    for ([_][]const u8{ "u", "a", "q+x", "u+q", ",", "u,g", "u+x,,g+x", "u+x,", ",u+x", "g=ux", "g=uo", "u=rx;g=r", "u=rwx g=r", "ug=ou", "+1", "X=" }) |t| {
        testing.expectError(error.InvalidMode, parse(arena_state.allocator(), t)) catch |e| {
            std.debug.print("'{s}' was taken as a mode\n", .{t});
            return e;
        };
    }
}

test "symbolic: who, ops, the umask for no who (vectors from GNU chmod's behaviour)" {
    // umask 022
    try expectMode("+x", 0o640, false, 0o022, 0o751);
    try expectMode("u+x", 0o640, false, 0o022, 0o740);
    try expectMode("g+w", 0o640, false, 0o022, 0o660);
    try expectMode("o-r", 0o640, false, 0o022, 0o640);
    try expectMode("a-w", 0o640, false, 0o022, 0o440);
    try expectMode("a=r", 0o640, false, 0o022, 0o444);
    try expectMode("u=rwx,g=rx,o=", 0o640, false, 0o022, 0o750);
    try expectMode("u=rw,go=r", 0o600, false, 0o022, 0o644);
    try expectMode("-w", 0o777, false, 0o022, 0o577);
    try expectMode("-r", 0o777, false, 0o022, 0o333);
    try expectMode("-x", 0o777, false, 0o022, 0o666);
    try expectMode("=w", 0o777, false, 0o022, 0o200);
    try expectMode("=r", 0o777, false, 0o022, 0o444);
    try expectMode("=x", 0o777, false, 0o022, 0o111);
    try expectMode("=rw", 0o777, false, 0o022, 0o644);
    try expectMode("-rw", 0o777, false, 0o022, 0o133);
    try expectMode("-wx", 0o777, false, 0o022, 0o466);
    try expectMode("+w", 0o000, false, 0o022, 0o200);
    try expectMode("+r", 0o000, false, 0o022, 0o444);
    try expectMode("+rwx", 0o000, false, 0o022, 0o755);
    try expectMode("+rwx", 0o640, false, 0o022, 0o755);
    try expectMode("a+rwx", 0o000, false, 0o022, 0o777);
    try expectMode("g-w", 0o777, false, 0o022, 0o757);
    try expectMode("o-w", 0o777, false, 0o022, 0o775);
    try expectMode("=", 0o777, false, 0o022, 0);
    try expectMode("a=", 0o777, false, 0o022, 0);
    try expectMode("+", 0o640, false, 0o022, 0o640);
    try expectMode("u+", 0o640, false, 0o022, 0o640);
    try expectMode("u=", 0o640, false, 0o022, 0o040);
    try expectMode("ugoa=r", 0o640, false, 0o022, 0o444);
    try expectMode("uu+x", 0o640, false, 0o022, 0o740);
    try expectMode("u+rr", 0o640, false, 0o022, 0o640);
    // other umasks
    try expectMode("-r", 0o777, false, 0o077, 0o377);
    try expectMode("+x", 0o000, false, 0o077, 0o100);
    try expectMode("+rwx", 0o640, false, 0o077, 0o740);
    try expectMode("=rw", 0o777, false, 0o077, 0o600);
    try expectMode("=u", 0o777, false, 0o077, 0o700);
    try expectMode("-w", 0o777, false, 0o002, 0o557);
    try expectMode("+w", 0o000, false, 0o002, 0o220);
    try expectMode("=rw", 0o777, false, 0o002, 0o664);
    try expectMode("=u", 0o777, false, 0o002, 0o775);
}

test "symbolic: copies, several ops, the order of clauses" {
    try expectMode("g=u", 0o640, false, 0o022, 0o660);
    try expectMode("u=g", 0o640, false, 0o022, 0o440);
    try expectMode("o=u", 0o640, false, 0o022, 0o646);
    try expectMode("g=o", 0o640, false, 0o022, 0o600);
    try expectMode("a=u", 0o640, false, 0o022, 0o666);
    try expectMode("u=rwx,g=u,o=g", 0o640, false, 0o022, 0o777);
    try expectMode("a+x,u-x", 0o640, false, 0o022, 0o651);
    try expectMode("u+x+w", 0o640, false, 0o022, 0o740);
    try expectMode("=r+w", 0o640, false, 0o022, 0o644);
    try expectMode("u=r-w", 0o640, false, 0o022, 0o440);
    try expectMode("a-rwx,u+r", 0o640, false, 0o022, 0o400);
    try expectMode("go=rx,u+w", 0o640, false, 0o022, 0o655);
    try expectMode("u=rw,u-w", 0o640, false, 0o022, 0o440);
    try expectMode("o+x,g=o", 0o640, false, 0o022, 0o611);
    try expectMode("g=u", 0o000, false, 0o022, 0o000);
    try expectMode("o=u", 0o740, false, 0o022, 0o747);
    // =u with no who: the copy is held back by the umask
    try expectMode("=u", 0o777, false, 0o022, 0o755);
    try expectMode("=u", 0o640, false, 0o022, 0o644);
    try expectMode("g=rwx,+x", 0o000, false, 0o022, 0o171);
    try expectMode("g=rwx,+x", 0o640, false, 0o002, 0o771);
}

test "symbolic: s and t" {
    try expectMode("+s", 0o640, false, 0o022, 0o6640);
    try expectMode("-s", 0o6777, false, 0o022, 0o777);
    try expectMode("u+s", 0o640, false, 0o022, 0o4640);
    try expectMode("g+s", 0o640, false, 0o022, 0o2640);
    try expectMode("o+s", 0o640, false, 0o022, 0o640);
    try expectMode("+t", 0o640, false, 0o022, 0o1640);
    try expectMode("u+t", 0o640, false, 0o022, 0o640);
    try expectMode("g+t", 0o640, false, 0o022, 0o640);
    try expectMode("o+t", 0o640, false, 0o022, 0o1640);
    try expectMode("a+rwxst", 0o640, false, 0o022, 0o7777);
    try expectMode("=s", 0o777, false, 0o022, 0o6000);
    try expectMode("a=t", 0o4755, false, 0o022, 0o1000);
    try expectMode("u=rwxs", 0o640, false, 0o022, 0o4740);
    try expectMode("g=rs", 0o640, false, 0o022, 0o2640);
    try expectMode("u=t", 0o640, false, 0o022, 0o040);
    try expectMode("ug=t", 0o640, false, 0o022, 0o000);
    try expectMode("o=s", 0o4755, false, 0o022, 0o4750);
    try expectMode("u=rwx", 0o6755, false, 0o022, 0o2755);
    try expectMode("a=rwx", 0o6755, false, 0o022, 0o777);
    try expectMode("u-s", 0o6755, false, 0o022, 0o2755);
    try expectMode("g-s", 0o6755, false, 0o022, 0o4755);
    try expectMode("u+s,u-s", 0o6755, false, 0o022, 0o2755);
    try expectMode("a=rx,g+s", 0o6755, false, 0o022, 0o2555);
    try expectMode("g=u,u-s", 0o6755, false, 0o022, 0o775);
}

test "symbolic: X is judged on the mode before the whole text" {
    try expectMode("a+X", 0o640, false, 0o022, 0o640);
    try expectMode("a+X", 0o740, false, 0o022, 0o751);
    try expectMode("a+X", 0o640, true, 0o022, 0o751);
    try expectMode("u+X", 0o640, true, 0o022, 0o740);
    try expectMode("go+X", 0o640, true, 0o022, 0o651);
    try expectMode("g+X,o+X", 0o640, true, 0o022, 0o651);
    try expectMode("+X", 0o777, false, 0o022, 0o777);
    try expectMode("=X", 0o777, false, 0o022, 0o111);
    try expectMode("=X", 0o640, false, 0o022, 0o000);
    try expectMode("-X", 0o777, false, 0o022, 0o666);
    // the x given by u+x does not count for g+X
    try expectMode("u+x,g+X", 0o640, false, 0o022, 0o740);
    try expectMode("=rX", 0o6755, false, 0o022, 0o555);
}

test "symbolic on directories keep set-user-ID and set-group-ID unless named" {
    try expectMode("u=rwx", 0o6755, true, 0o022, 0o6755);
    try expectMode("a=rwx", 0o6755, true, 0o022, 0o6777);
    try expectMode("=rx", 0o6755, true, 0o022, 0o6555);
    try expectMode("=r", 0o6755, true, 0o022, 0o6444);
    try expectMode("a=", 0o6755, true, 0o022, 0o6000);
    try expectMode("a=", 0o1755, true, 0o022, 0);
    try expectMode("u=s", 0o6755, true, 0o022, 0o6055);
    try expectMode("u=s", 0o1755, true, 0o022, 0o5055);
    try expectMode("u=t", 0o6755, true, 0o022, 0o6055);
    try expectMode("g=s", 0o6755, true, 0o022, 0o6705);
    try expectMode("g=s", 0o1755, true, 0o022, 0o3705);
    try expectMode("a=t", 0o6755, true, 0o022, 0o7000);
    try expectMode("o=t", 0o2755, true, 0o022, 0o3750);
    try expectMode("ug=", 0o6755, true, 0o022, 0o6005);
    try expectMode("g-s", 0o6755, true, 0o022, 0o4755);
    try expectMode("g-s", 0o2755, true, 0o022, 0o755);
    try expectMode("u+s", 0o2755, true, 0o022, 0o6755);
    try expectMode("-t", 0o7755, true, 0o022, 0o6755);
    try expectMode("g=u", 0o6755, true, 0o022, 0o6775);
    try expectMode("u=g", 0o6755, true, 0o022, 0o6555);
    try expectMode("g=u,u-s", 0o6755, true, 0o022, 0o2775);
    try expectMode("u=rwx,g-s", 0o6755, true, 0o022, 0o4755);
    try expectMode("g=rwxs", 0o1755, true, 0o022, 0o3775);
}

test "symbolic text of a mode" {
    try testing.expectEqualStrings("rwxr-xr-x", &symbolic(0o755));
    try testing.expectEqualStrings("rw-r-----", &symbolic(0o640));
    try testing.expectEqualStrings("---------", &symbolic(0));
    try testing.expectEqualStrings("rwsr-sr-x", &symbolic(0o6755));
    try testing.expectEqualStrings("rwxrwxrwt", &symbolic(0o1777));
    try testing.expectEqualStrings("r-Sr-Sr-T", &symbolic(0o7444));
}

test "umask is a plain permission mask; the user is known" {
    try testing.expect(umask() <= 0o777);
}

test "joinPath: /, no separator doubled" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    try testing.expectEqualStrings("d/f", try joinPath(a, "d", "f"));
    try testing.expectEqualStrings("d/f", try joinPath(a, "d/", "f"));
    try testing.expectEqualStrings("./f", try joinPath(a, ".", "f"));
    try testing.expectEqualStrings("/f", try joinPath(a, "/", "f"));
    try testing.expectEqualStrings("f", try joinPath(a, "", "f"));
    try testing.expectEqualStrings("a/b/f", try joinPath(a, "a/b", "f"));
    try testing.expectEqualStrings("d/", try joinPath(a, "d", ""));
    if (is_windows) {
        try testing.expectEqualStrings("d\\e/f", try joinPath(a, "d\\e", "f"));
        try testing.expectEqualStrings("d\\f", try joinPath(a, "d\\", "f"));
        try testing.expectEqualStrings("d\\e/f", try joinPath(a, "d\\e/", "f"));
        try testing.expectEqualStrings("d/e\\f", try joinPath(a, "d/e\\", "f"));
        try testing.expectEqualStrings("C:/f", try joinPath(a, "C:/", "f"));
        try testing.expectEqualStrings("C:f", try joinPath(a, "C:", "f"));
        try testing.expectEqualStrings("C:\\x/f", try joinPath(a, "C:\\x/", "f"));
    }
}

test "winBadName: wildcards, |, control characters; a \\\\?\\ prefix is not one" {
    if (!is_windows) return;
    for ([_][]const u8{ "a*b", "a?", "x<y", "x>y", "a\"b", "a|b", "a\tb", "d/e*" }) |p| try std.testing.expect(winBadName(p));
    for ([_][]const u8{ "a", "C:\\x\\y", "d/e", "\\\\?\\C:\\x", "\\\\.\\NUL", "\\??\\C:\\x", "a b", "a:b" }) |p| try std.testing.expect(!winBadName(p));
    try std.testing.expectError(error.BadPathName, access(std.testing.io, Io.Dir.cwd(), "a*b", .{}));
}
