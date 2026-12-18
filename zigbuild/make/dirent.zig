//! opendir, readdir and closedir for make's Windows build (backlog N15-7),
//! in place of mingw-w64's (zig's lib/libc/mingw/misc/dirent.c), whose
//! opendir copies `_tfullpath(..., MAX_PATH)`'s result unchecked: for a
//! directory past MAX_PATH the buffer stays unset, and make stopped with
//! "readdir <dir>: Illegal byte sequence" on a target there, for a build,
//! an up-to-date run and `$(wildcard)` (b15-native F54). These take any
//! length: the search goes to Windows as mingw-w64's did (the directory's
//! absolute path and `\*`, FindFirstFile's order, "." and ".." included),
//! in its `\\?\` form past MAX_PATH (zigbuild/winpath), with the system's
//! LongPathsEnabled off or on. `struct dirent` is mingw-w64's dirent.h's;
//! make uses DIR only through these functions. errno as mingw-w64's: 0
//! at the end of a directory, else the error's.
const std = @import("std");
const longpath = @import("longpath");

const HANDLE = *anyopaque;
const invalid_handle: usize = std.math.maxInt(usize);
const FILETIME = extern struct { lo: u32, hi: u32 };
const WIN32_FIND_DATAW = extern struct {
    dwFileAttributes: u32,
    ftCreationTime: FILETIME,
    ftLastAccessTime: FILETIME,
    ftLastWriteTime: FILETIME,
    nFileSizeHigh: u32,
    nFileSizeLow: u32,
    dwReserved0: u32,
    dwReserved1: u32,
    cFileName: [longpath.max_path:0]u16,
    cAlternateFileName: [14:0]u16,
};
const file_attribute_directory = 0x10;
const invalid_file_attributes = 0xffffffff;

extern "kernel32" fn FindFirstFileW(name: [*:0]const u16, data: *WIN32_FIND_DATAW) callconv(.winapi) usize;
extern "kernel32" fn FindNextFileW(h: usize, data: *WIN32_FIND_DATAW) callconv(.winapi) c_int;
extern "kernel32" fn FindClose(h: usize) callconv(.winapi) c_int;
extern "kernel32" fn GetFileAttributesW(name: [*:0]const u16) callconv(.winapi) u32;
extern "kernel32" fn GetLastError() callconv(.winapi) u32;
extern "kernel32" fn MultiByteToWideChar(cp: u32, flags: u32, s: [*:0]const u8, n: c_int, w: ?[*]u16, wn: c_int) callconv(.winapi) c_int;
extern "kernel32" fn WideCharToMultiByte(cp: u32, flags: u32, w: [*:0]const u16, wn: c_int, s: ?[*]u8, n: c_int, def: ?[*:0]const u8, used: ?*c_int) callconv(.winapi) c_int;
extern "c" fn _errno() *c_int;

const ENOENT = 2;
const ENOMEM = 12;
const EACCES = 13;
const EFAULT = 14;
const ENOTDIR = 20;
const EINVAL = 22;

/// mingw-w64's dirent.h.
const Dirent = extern struct {
    d_ino: c_long,
    d_reclen: c_ushort,
    d_namlen: c_ushort,
    d_name: [longpath.max_path]u8,
};

const Dir = struct {
    ent: Dirent,
    /// the search: `<absolute path>\*`, or its \\?\ form
    pattern: [*:0]u16,
    handle: usize,
    state: enum { start, reading, done },
};

/// The C runtime's errno for a FindFirstFile/FindNextFile error, as
/// _findfirst's (the UCRT's __acrt_errno_map_os_error).
fn errnoOf(err: u32) c_int {
    return switch (err) {
        2, 3, 18, 123, 161, 206 => ENOENT, // not found, no more files, bad name, too long
        5 => EACCES,
        8, 14 => ENOMEM,
        else => EINVAL,
    };
}

fn toWide(s: [*:0]const u8) ?[*:0]u16 {
    const n = MultiByteToWideChar(0, 0, s, -1, null, 0);
    if (n <= 0) return null;
    const m = std.c.malloc(@as(usize, @intCast(n)) * 2) orelse return null;
    const w: [*]u16 = @ptrCast(@alignCast(m));
    _ = MultiByteToWideChar(0, 0, s, -1, w, n);
    return w[0 .. @as(usize, @intCast(n)) - 1 :0].ptr;
}

export fn opendir(name: ?[*:0]const u8) ?*Dir {
    _errno().* = 0;
    const n = name orelse {
        _errno().* = EFAULT;
        return null;
    };
    if (n[0] == 0) {
        _errno().* = ENOTDIR;
        return null;
    }
    const w = toWide(n) orelse {
        _errno().* = ENOMEM;
        return null;
    };
    defer std.c.free(w);
    const lw = longpath.longW(w);
    defer if (lw) |l| std.c.free(l);
    const attrs = GetFileAttributesW(lw orelse w);
    if (attrs == invalid_file_attributes) {
        _errno().* = ENOENT;
        return null;
    }
    if (attrs & file_attribute_directory == 0) {
        _errno().* = ENOTDIR;
        return null;
    }
    // the name, a separator unless it ends with one, and `*`; its
    // absolute form (as _tfullpath's), \\?\ past MAX_PATH
    const len = std.mem.len(w);
    const sep: usize = if (w[len - 1] == '/' or w[len - 1] == '\\') 0 else 1;
    const pm = std.c.malloc((len + sep + 2) * 2) orelse {
        _errno().* = ENOMEM;
        return null;
    };
    const p: [*]u16 = @ptrCast(@alignCast(pm));
    @memcpy(p[0..len], w[0..len]);
    if (sep == 1) p[len] = '\\';
    p[len + sep] = '*';
    p[len + sep + 1] = 0;
    const pz = p[0 .. len + sep + 1 :0].ptr;
    const pattern = longpath.longW(pz) orelse longpath.fullW(pz) orelse {
        std.c.free(pz);
        _errno().* = ENOENT;
        return null;
    };
    std.c.free(pz);
    const dm = std.c.malloc(@sizeOf(Dir)) orelse {
        std.c.free(pattern);
        _errno().* = ENOMEM;
        return null;
    };
    const d: *Dir = @ptrCast(@alignCast(dm));
    d.* = .{
        .ent = .{ .d_ino = 0, .d_reclen = 0, .d_namlen = 0, .d_name = @splat(0) },
        .pattern = pattern,
        .handle = invalid_handle,
        .state = .start,
    };
    return d;
}

export fn readdir(dir: ?*Dir) ?*Dirent {
    _errno().* = 0;
    const d = dir orelse {
        _errno().* = EFAULT;
        return null;
    };
    var data: WIN32_FIND_DATAW = undefined;
    while (true) {
        switch (d.state) {
            .done => return null,
            .start => {
                d.handle = FindFirstFileW(d.pattern, &data);
                if (d.handle == invalid_handle) {
                    _errno().* = errnoOf(GetLastError());
                    d.state = .done;
                    return null;
                }
                d.state = .reading;
            },
            .reading => {
                if (FindNextFileW(d.handle, &data) == 0) {
                    const err = GetLastError();
                    if (err != 18) _errno().* = errnoOf(err); // ERROR_NO_MORE_FILES: 0
                    _ = FindClose(d.handle);
                    d.handle = invalid_handle;
                    d.state = .done;
                    return null;
                }
            },
        }
        // the name in the ANSI code page (UTF-8 under make's manifest); one
        // that does not fit d_name is left out
        const got = WideCharToMultiByte(0, 0, &data.cFileName, -1, &d.ent.d_name, d.ent.d_name.len, null, null);
        if (got > 0) {
            d.ent.d_namlen = @intCast(got - 1);
            return &d.ent;
        }
    }
}

export fn closedir(dir: ?*Dir) c_int {
    _errno().* = 0;
    const d = dir orelse {
        _errno().* = EFAULT;
        return -1;
    };
    if (d.handle != invalid_handle) _ = FindClose(d.handle);
    std.c.free(d.pattern);
    std.c.free(d);
    return 0;
}

comptime {
    // the patches' functions (w32/pathstuff.c) come with this object
    _ = &longpath.rz_long_path;
    _ = &longpath.rz_full_path;
}
