//! Paths past MAX_PATH (260 characters) for r-zig's Windows builds of GNU
//! make and Info-ZIP zip (zigbuild/make, zigbuild/zip; backlog N15-7).
//!
//! Windows' file calls take a path of MAX_PATH characters or more only in
//! its `\\?\` form, unless the program's manifest is longPathAware and the
//! system's LongPathsEnabled is set; make's and zip's manifests are, but
//! Windows' default setting is off. busybox-w32's patch 0004 gives its
//! file calls the `\\?\` form of such a path (zigbuild/busybox), and MSYS2
//! and Git for Windows (core.longpaths) do the same; these functions give
//! it to make's and zip's patches (their patches/), which call them where
//! the tool hands a path to Windows:
//!
//!   rz_long_path(path)   the `\\?\` form of a path whose absolute form has
//!                        MAX_PATH less 12 characters (CreateDirectory's
//!                        limit) or more, in the ANSI code page (UTF-8
//!                        under make's and zip's manifests), from malloc;
//!                        NULL for a shorter path, which goes as before
//!   rz_long_pathw(path)  the same in UTF-16
//!   rz_full_path(path)   GetFullPathNameW's absolute path (_fullpath's) at
//!                        any length, in the ANSI code page, from malloc
//!   rz_full_pathw(path)  the same in UTF-16
//!
//! The `\\?\` form is GetFullPathNameW's absolute path ('/' made '\', "."
//! and ".." resolved) after `\\?\`, or `\\?\UNC\` for `\\server\share`; a
//! path that already starts with `\\?\` or `\\.\` (a device) stays as it
//! is. Each returns NULL on an error too, and the caller then passes the
//! path unchanged.
const std = @import("std");

pub const max_path = 260;
/// CreateDirectory's limit: room for an 8.3 file name in the directory.
pub const limit = max_path - 12;

const cp_acp = 0;

extern "kernel32" fn GetFullPathNameW(name: [*:0]const u16, len: u32, buf: ?[*]u16, file: ?*?[*:0]u16) callconv(.winapi) u32;
extern "kernel32" fn GetCurrentDirectoryW(len: u32, buf: ?[*]u16) callconv(.winapi) u32;
extern "kernel32" fn MultiByteToWideChar(cp: u32, flags: u32, s: [*:0]const u8, n: c_int, w: ?[*]u16, wn: c_int) callconv(.winapi) c_int;
extern "kernel32" fn WideCharToMultiByte(cp: u32, flags: u32, w: [*:0]const u16, wn: c_int, s: ?[*]u8, n: c_int, def: ?[*:0]const u8, used: ?*c_int) callconv(.winapi) c_int;

fn isSep(c: u16) bool {
    return c == '/' or c == '\\';
}

/// `\\?\...` or `\\.\...`, with either separator.
fn isPrefixed(p: []const u16) bool {
    return p.len >= 4 and isSep(p[0]) and isSep(p[1]) and (p[2] == '?' or p[2] == '.') and isSep(p[3]);
}

fn alloc(comptime T: type, n: usize) ?[*]T {
    const m = std.c.malloc(n * @sizeOf(T)) orelse return null;
    return @ptrCast(@alignCast(m));
}

/// GetFullPathNameW's absolute path of `path`, from malloc, with `room`
/// unused characters before it (for a prefix); its length in `len`.
fn fullPath(path: [*:0]const u16, room: usize, len: *usize) ?[*]u16 {
    const n = GetFullPathNameW(path, 0, null, null);
    if (n == 0) return null;
    const buf = alloc(u16, room + n) orelse return null;
    const got = GetFullPathNameW(path, n, buf + room, null);
    if (got == 0 or got >= n) {
        std.c.free(buf);
        return null;
    }
    len.* = got;
    return buf;
}

/// The `\\?\` form of `path` (UTF-16), from malloc, or null (above).
pub fn longW(path: [*:0]const u16) ?[*:0]u16 {
    const p = std.mem.span(path);
    if (isPrefixed(p)) return null;
    var len = p.len;
    const drive_abs = p.len >= 3 and p[1] == ':' and isSep(p[2]);
    const unc = p.len >= 2 and isSep(p[0]) and isSep(p[1]);
    if (!drive_abs and !unc) len += GetCurrentDirectoryW(0, null);
    if (len < limit) return null;

    // "\\?\UNC" is 7 characters: the absolute path goes 7 in, so that
    // either prefix fits before it
    const room = 7;
    var n: usize = 0;
    const buf = fullPath(path, room, &n) orelse return null;
    const full = buf[room .. room + n];
    if (isPrefixed(full) or n < 3) {
        std.c.free(buf);
        return null;
    }
    var start: usize = undefined;
    if (full[0] == '\\' and full[1] == '\\') {
        // \\server\share: \\?\UNC\server\share, in place of the first '\'
        start = room + 1 - 7;
        @memcpy(buf[start .. start + 7], std.unicode.utf8ToUtf16LeStringLiteral("\\\\?\\UNC"));
    } else {
        start = room - 4;
        @memcpy(buf[start .. start + 4], std.unicode.utf8ToUtf16LeStringLiteral("\\\\?\\"));
    }
    const out_len = room + n - start;
    // to the front: free() takes malloc's pointer
    std.mem.copyForwards(u16, buf[0..out_len], buf[start .. start + out_len]);
    buf[out_len] = 0;
    return buf[0..out_len :0].ptr;
}

/// GetFullPathNameW's absolute path of `path` (UTF-16), from malloc.
pub fn fullW(path: [*:0]const u16) ?[*:0]u16 {
    var n: usize = 0;
    const buf = fullPath(path, 0, &n) orelse return null;
    buf[n] = 0;
    return buf[0..n :0].ptr;
}

/// `s` (the ANSI code page) in UTF-16, from malloc.
fn toWide(s: [*:0]const u8) ?[*:0]u16 {
    const n = MultiByteToWideChar(cp_acp, 0, s, -1, null, 0);
    if (n <= 0) return null;
    const w = alloc(u16, @intCast(n)) orelse return null;
    if (MultiByteToWideChar(cp_acp, 0, s, -1, w, n) != n) {
        std.c.free(w);
        return null;
    }
    return w[0 .. @as(usize, @intCast(n)) - 1 :0].ptr;
}

/// `w` in the ANSI code page, from malloc.
pub fn toAnsi(w: [*:0]const u16) ?[*:0]u8 {
    const n = WideCharToMultiByte(cp_acp, 0, w, -1, null, 0, null, null);
    if (n <= 0) return null;
    const s = alloc(u8, @intCast(n)) orelse return null;
    if (WideCharToMultiByte(cp_acp, 0, w, -1, s, n, null, null) != n) {
        std.c.free(s);
        return null;
    }
    return s[0 .. @as(usize, @intCast(n)) - 1 :0].ptr;
}

pub export fn rz_long_pathw(path: ?[*:0]const u16) ?[*:0]u16 {
    return longW(path orelse return null);
}

pub export fn rz_long_path(path: ?[*:0]const u8) ?[*:0]u8 {
    const p = path orelse return null;
    // the length check first, as longW's, without a conversion: a short
    // path (nearly every one) costs a strlen
    const n = std.mem.len(p);
    const drive_abs = n >= 3 and p[1] == ':' and (p[2] == '/' or p[2] == '\\');
    const unc = n >= 2 and (p[0] == '/' or p[0] == '\\') and (p[1] == '/' or p[1] == '\\');
    if (n < limit and (drive_abs or unc or n + GetCurrentDirectoryW(0, null) < limit)) return null;
    const w = toWide(p) orelse return null;
    defer std.c.free(w);
    const l = longW(w) orelse return null;
    defer std.c.free(l);
    return toAnsi(l);
}

pub export fn rz_full_pathw(path: ?[*:0]const u16) ?[*:0]u16 {
    return fullW(path orelse return null);
}

pub export fn rz_full_path(path: ?[*:0]const u8) ?[*:0]u8 {
    const w = toWide(path orelse return null) orelse return null;
    defer std.c.free(w);
    const full = fullW(w) orelse return null;
    defer std.c.free(full);
    return toAnsi(full);
}
