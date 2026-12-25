//! The spellings Windows needs and MSYS2 writes: drive paths (`/c/dir` for
//! `C:/dir`), the arguments a native program gets, the names of the
//! environment. Pure string functions, so that every OS tests them; the
//! callers (the shell, the test applet, main.zig) use them on Windows only,
//! where `/c/x` is a drive path. On linux and macOS `/c/x` is an ordinary path
//! and nothing here is called.
//!
//! The reference is MSYS2's own behaviour, probed on a real machine (Git for
//! Windows' bash and tools, started from cmd), narrowed where the project chose
//! to (win-parity.txt, patch 0001: only drive letters, no mount table, no
//! quotes or globs, a bare `/c` argument stays).
//!
//! # `drivePath`: a path the shell itself opens
//!
//! `/c/Windows/x` is `C:/Windows/x`, `/c/` and `/c` are `C:/`; the letter is
//! upper-cased (MSYS2 does), the rest is not touched (no backslash is turned).
//! The shell uses it for a command named by a path, `cd`, `pushd`, a
//! redirection's target, `.`/`source`, and the operand of a file test.
//! Nothing else is a drive path: `/cc/x`, `/1/x`, `//c/x`, `c:/x` stay.
//!
//! # `nativeArg`: an argument of a program that is not this one
//!
//! (MSYS2's runtime converts them for every native program an MSYS program
//! starts; busybox's patch 0001 did, narrower.) The argument is left alone when
//! it has a `"`, a `'` or a glob character (`* ? [`), or no `/`. Else a path
//! may start at these places, and where `/X/` (a letter, then `/` or `\`)
//! stands there it becomes `X:/`:
//!   - the start of the argument (`/c/x`);
//!   - after `-` and one letter (`-I/c/x`, `-o/c/x`), not after a longer
//!     option name (`-isystem/c/x`: MSYS2 leaves it too);
//!   - after `@` at the start (a response file);
//!   - after any `=` (`VAR=/c/x`, `--prefix=/c/x`, `a=b=/c/x`), also when `-`
//!     and one letter follow (`-DX=-I/c/a`: the first only);
//!   - in an argument that starts with `-`, after `,` or `:` (`-Wl,-rpath,/c/x`);
//!     a colon behind a letter and before `/` or `\` is a drive's colon
//!     (`-IC:/a/x`, `-DF=-IC:/a -IC:/b` stay as they are, and `-Lname:/c/x` is
//!     not converted, which MSYS2 would).
//! A bare `/c` (nothing after the letter, or a character that is not a
//! separator) is never converted, unlike MSYS2: it is a switch of cmd.
//! An argument `//word` (two slashes, then a word with no more `/` or `\`),
//! at the start or after `=`, loses one slash: `//c` is `/c`, as libtool writes
//! `cmd //c echo`; `//server/share` and `//c/x` stay. No separators are
//! turned: a list `/c/a:/d/b` becomes `C:/a:/d/b`, where MSYS2 writes
//! `C:\a;D:\b` (no mount table, no list conversion: say `;` and `C:` yourself).
//! Nothing at all is done when the environment has `MSYS_NO_PATHCONV` (set, to
//! any value) or when `MSYS2_ARG_CONV_EXCL` lists the argument (`;`-separated
//! prefixes, `*` for every argument): `excluded`.
//!
//! # `envName`: the names of the environment
//!
//! Windows' own names are mixed case (`Path`, `ComSpec`, `SystemRoot`) and a
//! program's lookup ignores case, but a script writes `$SYSTEMROOT`. MSYS2's
//! bash, probed by starting it from cmd with each name in several spellings,
//! upper-cases exactly these: PATH, SYSTEMROOT, WINDIR, COMSPEC, PROGRAMFILES,
//! COMMONPROGRAMFILES, SYSTEMDRIVE, TEMP, TMP (and PATHEXT, which Windows
//! writes in upper case anyway). Every other name is left as it is
//! (`ProgramData`, `ProgramW6432`, `UserProfile` and `PSModulePath` are not
//! changed: a script that wants them writes them as Windows does).
const std = @import("std");
const builtin = @import("builtin");
const Allocator = std.mem.Allocator;

fn isLetter(c: u8) bool {
    return std.ascii.isAlphabetic(c);
}

fn isSep(c: u8) bool {
    return c == '/' or c == '\\';
}

/// Whether `s` starts with `/X` and then a separator or the end: the shell's drive path.
fn driveLen(s: []const u8) ?usize {
    if (s.len >= 2 and s[0] == '/' and isLetter(s[1]) and (s.len == 2 or isSep(s[2]))) return 2;
    return null;
}

/// `/c/x` as `C:/x`; `/c` and `/c/` as `C:/`; any other text as it is.
pub fn drivePath(arena: Allocator, s: []const u8) Allocator.Error![]const u8 {
    _ = driveLen(s) orelse return s;
    const rest: []const u8 = if (s.len == 2) "/" else s[2..];
    const out = try arena.alloc(u8, 2 + rest.len);
    out[0] = std.ascii.toUpper(s[1]);
    out[1] = ':';
    @memcpy(out[2..], rest);
    return out;
}

/// Whether the ':' at `i` is a Windows drive's colon: a letter before it, a
/// separator after it.
fn driveColon(a: []const u8, i: usize) bool {
    return i >= 1 and isLetter(a[i - 1]) and i + 1 < a.len and isSep(a[i + 1]);
}

/// Whether a path may start at `j` in the argument `a` (rules in the header).
fn mayStart(a: []const u8, j: usize) bool {
    if (j == 0) return true;
    if (j == 1 and a[0] == '@') return true;
    if (j == 2 and a[0] == '-' and isLetter(a[1])) return true;
    if (a[j - 1] == '=') return true;
    // `=-I/c/x`: an option letter after an '=' (the first one)
    if (j >= 3 and a[j - 3] == '=' and a[j - 2] == '-' and isLetter(a[j - 1])) return true;
    if (a[0] == '-') {
        if (a[j - 1] == ',') return true;
        if (a[j - 1] == ':' and !driveColon(a, j - 1)) return true;
    }
    return false;
}

/// The argument as a native program should get it (header).
pub fn nativeArg(arena: Allocator, a: []const u8) Allocator.Error![]const u8 {
    if (a.len < 3) return a;
    if (std.mem.indexOfScalar(u8, a, '/') == null) return a;
    if (std.mem.indexOfAny(u8, a, "\"'*?[") != null) return a;
    var out: std.ArrayList(u8) = .empty;
    var changed = false;
    var copied: usize = 0; // a[0..copied] is in out
    var j: usize = 0;
    while (j < a.len) : (j += 1) {
        if (a[j] != '/' or !mayStart(a, j)) continue;
        // `//word`: an option, one slash less
        if (j + 1 < a.len and a[j + 1] == '/') {
            const word = a[j + 2 ..];
            if ((j == 0 or a[j - 1] == '=') and word.len > 0 and std.mem.indexOfAny(u8, word, "/\\") == null) {
                try out.appendSlice(arena, a[copied..j]);
                copied = j + 1;
                changed = true;
                break;
            }
            continue;
        }
        // `/X/`: a drive (a bare `/X` stays)
        if (j + 2 < a.len and isLetter(a[j + 1]) and isSep(a[j + 2])) {
            try out.appendSlice(arena, a[copied..j]);
            try out.append(arena, std.ascii.toUpper(a[j + 1]));
            try out.append(arena, ':');
            copied = j + 2;
            changed = true;
            j += 2;
        }
    }
    if (!changed) return a;
    try out.appendSlice(arena, a[copied..]);
    return out.items;
}

/// Whether `MSYS2_ARG_CONV_EXCL`'s value (`;`-separated prefixes, `*` for all)
/// keeps the argument as it is.
pub fn excluded(a: []const u8, excl: []const u8) bool {
    var it = std.mem.splitScalar(u8, excl, ';');
    while (it.next()) |p| {
        if (p.len == 0) continue;
        if (std.mem.eql(u8, p, "*")) return true;
        if (std.mem.startsWith(u8, a, p)) return true;
    }
    return false;
}

/// The name a variable of the environment has in the shell: upper case for the
/// names MSYS2 upper-cases (header), any other as it is.
pub fn envName(name: []const u8) []const u8 {
    inline for (.{ "PATH", "PATHEXT", "SYSTEMROOT", "WINDIR", "COMSPEC", "PROGRAMFILES", "COMMONPROGRAMFILES", "SYSTEMDRIVE", "TEMP", "TMP" }) |n| {
        if (std.ascii.eqlIgnoreCase(name, n)) return n;
    }
    return name;
}

/// Applets whose every operand (and option argument that stands alone) is a
/// file name: the shell turns a drive path in their arguments (`cp /c/a x`),
/// as MSYS2's own tools read it. Not the applets that take patterns, scripts
/// or other text (echo, printf, grep, sed, awk, expr, basename, cut, tr ...):
/// `echo /c/x` prints `/c/x`, as MSYS2's echo does.
const file_applets = [_][]const u8{
    "cat",      "cp",     "mv",    "rm",    "ls",     "mkdir",   "rmdir",     "touch",     "stat",      "readlink",
    "realpath", "du",     "cmp",   "diff",  "tee",    "unlink",  "link",      "truncate",  "install",   "wc",
    "head",     "tail",   "chmod", "ln",    "md5sum", "sha1sum", "sha256sum", "sha384sum", "sha512sum", "cksum",
    "sum",      "base64", "tac",   "od",    "nl",     "fold",    "expand",    "unexpand",  "comm",      "join",
    "paste",    "uniq",   "sort",  "split", "mktemp", "which",
};

fn isFileApplet(name: []const u8) bool {
    for (file_applets) |n| if (std.mem.eql(u8, n, name)) return true;
    return false;
}

/// An argument of `find` ends the starting points where an expression starts.
fn findExprStart(a: []const u8) bool {
    return a.len > 0 and (a[0] == '-' or a[0] == '(' or a[0] == '!');
}

/// The arguments an applet gets: a whole argument that is a drive path (`/c/x`,
/// `/c/`, and the bare `/c`: `ls /c` lists the drive under MSYS2, and a file
/// tool has no switch of that shape) is a drive path for the applets of
/// `file_applets` (and `find`'s starting points). The shell uses it for an
/// applet it runs, main.zig for one started by its own name.
/// `args` does not hold the applet's name. The same slice when nothing changes.
pub fn appletArgs(arena: Allocator, name: []const u8, args: []const []const u8) Allocator.Error![]const []const u8 {
    const is_find = std.mem.eql(u8, name, "find");
    if (!is_find and !isFileApplet(name)) return args;
    var out: ?[][]const u8 = null;
    var past_options = false;
    for (args, 0..) |a, i| {
        if (is_find and (past_options or findExprStart(a))) {
            past_options = true;
            continue;
        }
        if (driveLen(a) == null) continue;
        if (out == null) out = try arena.dupe([]const u8, args);
        out.?[i] = try drivePath(arena, a);
    }
    return out orelse args;
}

const t = std.testing;

test "drivePath: the shell's own drive paths" {
    var arena_state: std.heap.ArenaAllocator = .init(t.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const table = [_][2][]const u8{
        .{ "/c/x", "C:/x" },
        .{ "/c/Windows/System32/whoami.exe", "C:/Windows/System32/whoami.exe" },
        .{ "/C/x", "C:/x" },
        .{ "/d/", "D:/" },
        .{ "/c", "C:/" },
        .{ "/z/a b/c", "Z:/a b/c" },
        .{ "/c\\x", "C:\\x" },
        .{ "/c/x\\y", "C:/x\\y" },
        .{ "/cc/x", "/cc/x" },
        .{ "/1/x", "/1/x" },
        .{ "//c/x", "//c/x" },
        .{ "c:/x", "c:/x" },
        .{ "C:/x", "C:/x" },
        .{ "/", "/" },
        .{ "", "" },
        .{ "/usr/bin", "/usr/bin" },
        .{ "x/c/y", "x/c/y" },
        .{ "./c/x", "./c/x" },
        .{ "/c:/x", "/c:/x" },
    };
    for (table) |c| try t.expectEqualStrings(c[1], try drivePath(arena, c[0]));
}

test "nativeArg: what MSYS2's runtime gives a native program, as the project narrowed it" {
    var arena_state: std.heap.ArenaAllocator = .init(t.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    // each line: the argument, then the result; the probes are of Git for Windows' bash 2026-12-20
    const table = [_][2][]const u8{
        // whole arguments
        .{ "/c/x", "C:/x" },
        .{ "/c/", "C:/" },
        .{ "/C/x", "C:/x" },
        .{ "/e/x", "E:/x" },
        .{ "/z/x", "Z:/x" },
        .{ "/c/Windows/System32", "C:/Windows/System32" },
        .{ "/c/x.exe", "C:/x.exe" },
        .{ "/c/x{a}", "C:/x{a}" },
        .{ "/c/x$y", "C:/x$y" },
        .{ "/c/x~", "C:/x~" },
        .{ "/c/x/../y", "C:/x/../y" },
        .{ "/c/x\\y", "C:/x\\y" },
        .{ "/c//x", "C://x" },
        .{ "/c/a b/c d", "C:/a b/c d" },
        .{ "/c/x -I/d/y", "C:/x -I/d/y" },
        .{ "/c/x,/d/y", "C:/x,/d/y" },
        .{ "/c/x=/d/y", "C:/x=D:/y" },
        .{ "/c/x:/d/y", "C:/x:/d/y" },
        .{ "/c/x;/d/y", "C:/x;/d/y" },
        // a bare drive stays
        .{ "/c", "/c" },
        .{ "/C", "/C" },
        .{ "-I/c", "-I/c" },
        .{ "--x=/c", "--x=/c" },
        .{ "/c;", "/c;" },
        // after an option letter
        .{ "-I/c/x", "-IC:/x" },
        .{ "-L/c/x", "-LC:/x" },
        .{ "-o/c/x", "-oC:/x" },
        .{ "-I/c/x/", "-IC:/x/" },
        .{ "-isystem/c/x", "-isystem/c/x" },
        .{ "-/c/x", "-/c/x" },
        .{ "--/c/x", "--/c/x" },
        .{ "-I /c/x", "-I /c/x" },
        // after =
        .{ "VAR=/c/x", "VAR=C:/x" },
        .{ "--prefix=/c/x", "--prefix=C:/x" },
        .{ "a=b=/c/x", "a=b=C:/x" },
        .{ "=/c/x", "=C:/x" },
        .{ "a=/c/x b", "a=C:/x b" },
        .{ "-D/c/x=/d/y", "-DC:/x=D:/y" },
        .{ "-DX=-I/c/a -I/c/b", "-DX=-IC:/a -I/c/b" },
        .{ "-DX=-I/c/a", "-DX=-IC:/a" },
        // after , and : in an option
        .{ "-Wl,/c/x", "-Wl,C:/x" },
        .{ "-Wl,-rpath,/c/x", "-Wl,-rpath,C:/x" },
        .{ "-Wl,--out-implib=/c/x,--foo", "-Wl,--out-implib=C:/x,--foo" },
        .{ "-I/c/x,/d/y", "-IC:/x,D:/y" },
        .{ "-X/c/x/:/d/y", "-XC:/x/:D:/y" },
        .{ "a,/c/x", "a,/c/x" },
        .{ ",/c/x", ",/c/x" },
        .{ "-D_=/c/x:/d/y", "-D_=C:/x:/d/y" },
        // a drive's own colon is never a separator
        .{ "C:/x", "C:/x" },
        .{ "-IC:/a/x", "-IC:/a/x" },
        .{ "-DCMAKE_C_FLAGS=-IC:/a", "-DCMAKE_C_FLAGS=-IC:/a" },
        .{ "-DCMAKE_C_FLAGS=-IC:/a -IC:/b", "-DCMAKE_C_FLAGS=-IC:/a -IC:/b" },
        .{ "-IC:/a -IC:/b", "-IC:/a -IC:/b" },
        .{ "-Lname:/c/x", "-Lname:/c/x" },
        .{ "a:/c/x", "a:/c/x" },
        .{ "/c:/x", "/c:/x" },
        .{ "-Wl,-rpath,C:\\x", "-Wl,-rpath,C:\\x" },
        // response files
        .{ "@/c/x", "@C:/x" },
        .{ "@C:/x", "@C:/x" },
        // not paths
        .{ "/cc/x", "/cc/x" },
        .{ "/1/x", "/1/x" },
        .{ "/usr/bin", "/usr/bin" },
        .{ "/tmp/x", "/tmp/x" },
        .{ "foo/c/x", "foo/c/x" },
        .{ "./c/x", "./c/x" },
        .{ "file:///c/x", "file:///c/x" },
        .{ "http://x/c/y", "http://x/c/y" },
        .{ "\\c\\x", "\\c\\x" },
        .{ "-I//c/x", "-I//c/x" },
        .{ "", "" },
        .{ "x", "x" },
        .{ "-c", "-c" },
        // quotes and globs
        .{ "\"/c/x\"", "\"/c/x\"" },
        .{ "'/c/x'", "'/c/x'" },
        .{ "/c/x\"", "/c/x\"" },
        .{ "a\"/c/x", "a\"/c/x" },
        .{ "/c/it's", "/c/it's" },
        .{ "/c/x*", "/c/x*" },
        .{ "/c/x?y", "/c/x?y" },
        .{ "/c/[ab]", "/c/[ab]" },
        .{ "-I/c/x*", "-I/c/x*" },
        // a double slash at the start is a switch (cmd //c), a UNC name stays
        .{ "//c", "/c" },
        .{ "//k", "/k" },
        .{ "//nologo", "/nologo" },
        .{ "//c:", "/c:" },
        .{ "a=//c", "a=/c" },
        .{ "//server/share", "//server/share" },
        .{ "//c/x", "//c/x" },
        .{ "//ab/cd", "//ab/cd" },
        .{ "-//c", "-//c" },
        .{ "x//c", "x//c" },
        .{ "//", "//" },
    };
    for (table) |c| try t.expectEqualStrings(c[1], try nativeArg(arena, c[0]));
}

test "excluded: MSYS2_ARG_CONV_EXCL" {
    try t.expect(excluded("/c/x", "*"));
    try t.expect(excluded("/c/x", "/c/;-X"));
    try t.expect(excluded("-Xfoo", "/c/;-X"));
    try t.expect(!excluded("/d/x", "/c/;-X"));
    try t.expect(!excluded("/c/x", ""));
    try t.expect(!excluded("/c/x", ";;"));
}

test "envName: the names MSYS2 upper-cases, and no other" {
    const upper = [_][]const u8{ "Path", "path", "PATH", "PathExt", "SystemRoot", "systemroot", "windir", "WinDir", "ComSpec", "comspec", "ProgramFiles", "CommonProgramFiles", "SystemDrive", "Temp", "temp", "Tmp" };
    for (upper) |n| {
        const got = envName(n);
        try t.expect(std.ascii.eqlIgnoreCase(got, n));
        for (got) |c| try t.expect(!std.ascii.isLower(c));
    }
    const same = [_][]const u8{ "ProgramData", "ProgramW6432", "UserProfile", "PSModulePath", "AppData", "LocalAppData", "ComputerName", "TMPDIR", "Tmpdir", "Home", "ProgramFiles(x86)", "CommonProgramW6432", "OS", "Os", "foo", "" };
    for (same) |n| try t.expectEqualStrings(n, envName(n));
}

test "appletArgs: the applets that take only files, whole arguments only" {
    var arena_state: std.heap.ArenaAllocator = .init(t.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const a1 = try appletArgs(arena, "cp", &.{ "-R", "/c/a", "/d/", "x", "/c", "-I/c/x", "/cc/x", "a=/c/x" });
    try t.expectEqual(@as(usize, 8), a1.len);
    try t.expectEqualStrings("-R", a1[0]);
    try t.expectEqualStrings("C:/a", a1[1]);
    try t.expectEqualStrings("D:/", a1[2]);
    try t.expectEqualStrings("x", a1[3]);
    try t.expectEqualStrings("C:/", a1[4]);
    try t.expectEqualStrings("-I/c/x", a1[5]);
    try t.expectEqualStrings("/cc/x", a1[6]);
    try t.expectEqualStrings("a=/c/x", a1[7]);
    // text applets are never touched
    const echo: []const []const u8 = &.{ "/c/x", "/d/y" };
    try t.expectEqual(echo.ptr, (try appletArgs(arena, "echo", echo)).ptr);
    for ([_][]const u8{ "printf", "grep", "sed", "awk", "expr", "basename", "dirname", "cut", "tr", "test", "[", "env", "xargs", "sh", "bash", "seq", "date" }) |n| {
        try t.expectEqual(echo.ptr, (try appletArgs(arena, n, echo)).ptr);
    }
    // nothing to change: the same slice
    const none: []const []const u8 = &.{ "a", "b" };
    try t.expectEqual(none.ptr, (try appletArgs(arena, "cat", none)).ptr);
    // find: the starting points, up to the first token of the expression
    const f = try appletArgs(arena, "find", &.{ "/c/a", "/d/b", "-name", "/c/x", "(", "/c/y" });
    try t.expectEqualStrings("C:/a", f[0]);
    try t.expectEqualStrings("D:/b", f[1]);
    try t.expectEqualStrings("/c/x", f[3]);
    try t.expectEqualStrings("/c/y", f[5]);
}

// ---------------------------------------------------------------------
// CR LF in what a program wrote (Windows)

/// Windows: a line a tool reads as text, without the CR that stood before
/// its line feed. A native program writes CR LF (cmd's `echo`, a `.bat`, any
/// C program on a text-mode stdout), and MSYS2's sed, grep and awk and those
/// of busybox for Windows read such a line without the CR (`grep 'a$'`,
/// awk's `length($0)`, sed's `s/$/X/`). `line` is a line that ended in a
/// line feed; a line the input's end cut short keeps its CR, as there.
/// Elsewhere the line as it is.
pub fn textLine(line: []const u8) []const u8 {
    return textLineOs(line, builtin.os.tag == .windows);
}

pub fn textLineOs(line: []const u8, windows: bool) []const u8 {
    if (windows and line.len > 0 and line[line.len - 1] == '\r') return line[0 .. line.len - 1];
    return line;
}

/// The output of a command substitution without its trailing newlines. On
/// Windows a CR before each of them goes too (`x=$(prog.exe)` is `hi`, not
/// `hi\r`), as in MSYS2's bash and in busybox for Windows; a CR elsewhere
/// stays (`a\r\nb`, and a last `k\r` with no line feed after it).
pub fn substEnd(out: []const u8) []const u8 {
    return substEndOs(out, builtin.os.tag == .windows);
}

pub fn substEndOs(out: []const u8, windows: bool) []const u8 {
    var n = out.len;
    while (n > 0 and out[n - 1] == '\n') {
        n -= 1;
        if (windows and n > 0 and out[n - 1] == '\r') n -= 1;
    }
    return out[0..n];
}

/// Text mode for a reader that takes its input in pieces (awk): every CR LF
/// of `data[start..]` becomes a line feed, in place; a CR that ends the data
/// stays until the next piece shows what follows it, and when the piece
/// starts with a line feed the CR before it (at `start - 1`, not below
/// `floor`: the bytes below are no longer the reader's) goes. The new length.
pub fn crlfInPlace(data: []u8, start: usize, floor: usize) usize {
    var w = start;
    if (start > floor and start < data.len and data[start - 1] == '\r' and data[start] == '\n') w = start - 1;
    var r = start;
    while (r < data.len) : (r += 1) {
        const c = data[r];
        if (c == '\r' and r + 1 < data.len and data[r + 1] == '\n') continue;
        data[w] = c;
        w += 1;
    }
    return w;
}

test "textLine, substEnd: the CR of a CR LF on Windows, nothing elsewhere" {
    try t.expectEqualStrings("hi", textLineOs("hi\r", true));
    try t.expectEqualStrings("hi\r", textLineOs("hi\r\r", true));
    try t.expectEqualStrings("", textLineOs("", true));
    try t.expectEqualStrings("hi\r", textLineOs("hi\r", false));
    try t.expectEqualStrings("hi", substEndOs("hi\r\n", true));
    try t.expectEqualStrings("k", substEndOs("k\r\n\r\n\n", true));
    try t.expectEqualStrings("a\r\nb", substEndOs("a\r\nb\r\n", true));
    try t.expectEqualStrings("k\r", substEndOs("k\r", true));
    try t.expectEqualStrings("k\r", substEndOs("k\r\r\n", true));
    try t.expectEqualStrings("", substEndOs("\r\n", true));
    try t.expectEqualStrings("hi\r", substEndOs("hi\r\n", false));
    try t.expectEqualStrings("hi", substEndOs("hi\n\n", false));
}

test "crlfInPlace: CR LF to LF across pieces" {
    var buf: [64]u8 = undefined;
    const Piece = struct {
        fn run(b: []u8, pieces: []const []const u8) []const u8 {
            var len: usize = 0;
            for (pieces) |p| {
                @memcpy(b[len..][0..p.len], p);
                len = crlfInPlace(b[0 .. len + p.len], len, 0);
            }
            return b[0..len];
        }
    };
    try t.expectEqualStrings("a\nb c\n", Piece.run(&buf, &.{"a\r\nb c\r\n"}));
    try t.expectEqualStrings("a\nb\n", Piece.run(&buf, &.{ "a\r", "\nb\r\n" }));
    try t.expectEqualStrings("a\rb\n", Piece.run(&buf, &.{ "a\r", "b\r", "\n" }));
    try t.expectEqualStrings("x\ry\nz\r", Piece.run(&buf, &.{"x\ry\r\nz\r"}));
    try t.expectEqualStrings("\n\n", Piece.run(&buf, &.{ "\r", "\n\r\n" }));
    try t.expectEqualStrings("a\r\r\n", Piece.run(&buf, &.{"a\r\r\r\n"}));
    // a CR below the floor is not the reader's any more
    var b2 = [_]u8{ 'a', '\r', '\n', 'b' };
    try t.expectEqual(@as(usize, 4), crlfInPlace(&b2, 2, 2));
}

// ---------------------------------------------------------------------
// PATH written with colons (Windows)

/// Windows: the value of PATH as the shell keeps it. A script written for
/// unix or for Rtools joins entries with a colon (`PATH="$HOME/.cargo/bin:$PATH"`),
/// and Windows' own list has `;`: every colon that separates becomes a `;`, so
/// that the shell's search and the programs it starts read one list. A colon
/// is a drive's when it is the second character of an entry and the first is
/// a letter (`C:/x`, `C:\x`, and `a:b`, which is why a directory named by one
/// letter cannot lead an entry); any other colon separates. As busybox for
/// Windows does when PATH is assigned (seen: `tt:uu:C:\w` is `tt;uu;C:\w`,
/// `C:/a:C:/b` is `C:/a;C:/b`, `.:C:\w` is `.;C:\w`, `a:b` stays); MSYS2 has
/// colons throughout. The value itself when it has no such colon.
pub fn pathList(arena: Allocator, value: []const u8) Allocator.Error![]const u8 {
    var out: ?[]u8 = null;
    var entry: usize = 0; // where the entry that holds `i` starts
    for (value, 0..) |c, i| {
        if (c == ';') {
            entry = i + 1;
        } else if (c == ':') {
            // (an entry may be written in double quotes: `"C:\Program Files\x"`)
            const first = if (entry < value.len and value[entry] == '"') entry + 1 else entry;
            const drive = i == first + 1 and std.ascii.isAlphabetic(value[first]);
            if (drive) continue;
            if (out == null) out = try arena.dupe(u8, value);
            out.?[i] = ';';
            entry = i + 1;
        }
    }
    return out orelse value;
}

test "pathList: a colon that separates is a semicolon, a drive's colon stays" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    const cases = [_][2][]const u8{
        .{ "C:\\a;C:\\b", "C:\\a;C:\\b" },
        .{ "C:/x/tt:C:\\a;C:\\b", "C:/x/tt;C:\\a;C:\\b" },
        .{ "C:\\a;C:\\b:C:/x/tt", "C:\\a;C:\\b;C:/x/tt" },
        .{ "tt:uu:C:\\a", "tt;uu;C:\\a" },
        .{ ".:C:\\a", ".;C:\\a" },
        .{ "C:\\a:.", "C:\\a;." },
        .{ "C:/a:D:/b", "C:/a;D:/b" },
        .{ "a:b;C:\\w", "a:b;C:\\w" },
        .{ "C:/a::C:/b:", "C:/a;;C:/b;" },
        .{ "/usr/bin:/bin:C:/x", "/usr/bin;/bin;C:/x" },
        .{ "C:/a;C:/b:C:/c", "C:/a;C:/b;C:/c" },
        .{ ":C:/a", ";C:/a" },
        .{ "C:", "C:" },
        .{ "", "" },
        .{ "bin", "bin" },
        .{ "\"C:\\Program Files\\x\":C:/y", "\"C:\\Program Files\\x\";C:/y" },
    };
    for (cases) |c| try t.expectEqualStrings(c[1], try pathList(a, c[0]));
    // nothing to change: the same slice
    const same = "C:\\a;C:\\b";
    try t.expect((try pathList(a, same)).ptr == same.ptr);
}
