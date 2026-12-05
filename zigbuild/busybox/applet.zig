//! r-zig's applet launcher for busybox-w32 (b15 decisions ND-D3 a, ND-D6
//! a): one small exe, copied into the build tools' usr/bin under each name
//! of zigbuild/toolchain/busybox.zig's `applets`, `long_tail` and
//! `aliases`, beside busybox.exe and its copies sh.exe and bash.exe
//! (`copies`). Inside busybox's sh every
//! applet runs by name without a file; a program that starts one itself
//! (GNU make's recipe line without a metacharacter, R's system2(),
//! cmake's execute_process: CreateProcess) needs a file named so. A copy
//! of busybox.exe per name costs 0.74 MB; this costs a few KB.
//!
//! Started as <name>.exe, it starts busybox.exe beside it as
//!   "<dir>\busybox.exe" <applet> <the rest of its own command line>
//! where <dir> is its directory as it was started (an 8.3 path stays one:
//! its long form can pass MAX_PATH where that does not, final review W2),
//! <applet> is <name> (its long name: R starts a program by its 8.3
//! short name, b14-review F-C11), or the applet an alias names (`gawk`:
//! busybox's `awk`), and the rest is its command line after argv[0] (as
//! the C runtime ends argv[0], final review W6), as it came: nothing is
//! unquoted or quoted again, so busybox parses the same arguments. It waits, and exits with busybox's exit code. Ctrl+C
//! reaches busybox (one console); the launcher ignores it with a handler
//! that returns TRUE and waits. Not with a NULL handler: Windows passes
//! that "ignore Ctrl+C" flag on to the processes it starts, and busybox
//! would ignore Ctrl+C too (Python's py launcher and uv's trampoline use a
//! handler for this reason; b15-native review R3).
//! busybox is in a job that ends with the launcher, so a killed launcher
//! (make interrupted) leaves no busybox behind; its own children break
//! away (JOB_OBJECT_LIMIT_SILENT_BREAKAWAY_OK, as Python's and uv's
//! launchers do).
//!
//! std only, Windows' kernel32 only; built by zigbuild/busybox/build.zig
//! (the `applet` artifact) for the busybox exe's target. The pure parts
//! (the name, the command line) are tested on any host (toolchain-test).
const std = @import("std");
const builtin = @import("builtin");
const mem = std.mem;

/// Names that start another applet: MSYS2's set had gawk (maps' and
/// mapdata's Makefile.win say `AWK = gawk`, the b15 census, ND-6),
/// busybox has awk. zigbuild/toolchain/busybox.zig's `aliases` is this
/// table (its test reads this file).
pub const aliases = [_][2][]const u8{
    .{ "gawk", "awk" },
};

/// The applet a launcher named `name` (ASCII, lower case, no .exe)
/// starts: an alias's, else its own name.
pub fn appletFor(name: []const u8) []const u8 {
    for (aliases) |a| if (mem.eql(u8, a[0], name)) return a[1];
    return name;
}

/// The program's name from its path (`\` or `/` separated): the last
/// component less a final ".exe" (any case), in lower case. Null when it
/// is not plain ASCII (no applet is), or empty.
pub fn nameOf(buf: []u8, path: []const u16) ?[]const u8 {
    var start: usize = 0;
    for (path, 0..) |c, i| if (c == '\\' or c == '/') {
        start = i + 1;
    };
    var base = path[start..];
    if (base.len >= 4) {
        const ext = base[base.len - 4 ..];
        if (ext[0] == '.' and lower(ext[1]) == 'e' and lower(ext[2]) == 'x' and lower(ext[3]) == 'e') base = base[0 .. base.len - 4];
    }
    if (base.len == 0 or base.len > buf.len) return null;
    for (base, 0..) |c, i| {
        if (c == 0 or c > 0x7f) return null;
        buf[i] = lower(c);
    }
    return buf[0..base.len];
}

fn lower(c: u16) u8 {
    const b: u8 = @intCast(c & 0x7f);
    return std.ascii.toLower(b);
}

/// The command line after argv[0], as the C runtime finds argv[0]'s end:
/// every `"` turns quoting on or off (no backslash escapes there), and
/// argv[0] ends at the first blank outside quotes; then the blanks after
/// it. `C:\a"b c"\seq.exe 3` is argv[0] `C:\ab c\seq.exe` and the rest
/// `3` (final review W6).
pub fn tail(cmd: []const u16) []const u16 {
    var i: usize = 0;
    var quoted = false;
    while (i < cmd.len) : (i += 1) {
        if (cmd[i] == '"') {
            quoted = !quoted;
        } else if (!quoted and (cmd[i] == ' ' or cmd[i] == '\t')) break;
    }
    while (i < cmd.len and (cmd[i] == ' ' or cmd[i] == '\t')) i += 1;
    return cmd[i..];
}

/// `<the directory of started>\busybox.exe` in `buf`, NUL-terminated:
/// started is the launcher's path as GetModuleFileNameW gives it, the
/// path it was started by (an 8.3 one stays one). null when it names no
/// directory or the buffer cannot hold the result.
pub fn busyboxPath(buf: []u16, started: []const u16) ?[:0]u16 {
    const exe = std.unicode.utf8ToUtf16LeStringLiteral("\\busybox.exe");
    const n = mem.lastIndexOfScalar(u16, started, '\\') orelse return null;
    if (n + exe.len + 1 > buf.len) return null;
    @memcpy(buf[0..n], started[0..n]);
    @memcpy(buf[n..][0..exe.len], exe);
    buf[n + exe.len] = 0;
    return buf[0 .. n + exe.len :0];
}

/// `"<busybox>" <applet>`, then ` <rest>` when there is a rest; the buffer
/// must hold it and a NUL.
pub fn commandLine(buf: []u16, busybox: []const u16, applet: []const u8, rest: []const u16) ?[:0]u16 {
    const n = 1 + busybox.len + 2 + applet.len + (if (rest.len > 0) 1 + rest.len else 0);
    if (n + 1 > buf.len) return null;
    var i: usize = 0;
    buf[i] = '"';
    i += 1;
    @memcpy(buf[i..][0..busybox.len], busybox);
    i += busybox.len;
    buf[i] = '"';
    buf[i + 1] = ' ';
    i += 2;
    for (applet) |c| {
        buf[i] = c;
        i += 1;
    }
    if (rest.len > 0) {
        buf[i] = ' ';
        @memcpy(buf[i + 1 ..][0..rest.len], rest);
        i += 1 + rest.len;
    }
    buf[i] = 0;
    return buf[0..i :0];
}

// --- Windows -------------------------------------------------------------

const BOOL = i32;
const DWORD = u32;
const HANDLE = *anyopaque;

const STARTUPINFOW = extern struct {
    cb: DWORD,
    lpReserved: ?[*:0]u16 = null,
    lpDesktop: ?[*:0]u16 = null,
    lpTitle: ?[*:0]u16 = null,
    dwX: DWORD = 0,
    dwY: DWORD = 0,
    dwXSize: DWORD = 0,
    dwYSize: DWORD = 0,
    dwXCountChars: DWORD = 0,
    dwYCountChars: DWORD = 0,
    dwFillAttribute: DWORD = 0,
    dwFlags: DWORD = 0,
    wShowWindow: u16 = 0,
    cbReserved2: u16 = 0,
    lpReserved2: ?*u8 = null,
    hStdInput: ?HANDLE = null,
    hStdOutput: ?HANDLE = null,
    hStdError: ?HANDLE = null,
};

const PROCESS_INFORMATION = extern struct {
    hProcess: HANDLE,
    hThread: HANDLE,
    dwProcessId: DWORD,
    dwThreadId: DWORD,
};

const JOBOBJECT_EXTENDED_LIMIT_INFORMATION = extern struct {
    PerProcessUserTimeLimit: i64 = 0,
    PerJobUserTimeLimit: i64 = 0,
    LimitFlags: DWORD = 0,
    MinimumWorkingSetSize: usize = 0,
    MaximumWorkingSetSize: usize = 0,
    ActiveProcessLimit: DWORD = 0,
    Affinity: usize = 0,
    PriorityClass: DWORD = 0,
    SchedulingClass: DWORD = 0,
    IoInfo: [6]u64 = @splat(0),
    ProcessMemoryLimit: usize = 0,
    JobMemoryLimit: usize = 0,
    PeakProcessMemoryUsed: usize = 0,
    PeakJobMemoryUsed: usize = 0,
};

const win = struct {
    extern "kernel32" fn GetCommandLineW() callconv(.winapi) [*:0]u16;
    extern "kernel32" fn GetModuleFileNameW(module: ?HANDLE, name: [*]u16, size: DWORD) callconv(.winapi) DWORD;
    extern "kernel32" fn GetLongPathNameW(short: [*:0]const u16, long: [*]u16, size: DWORD) callconv(.winapi) DWORD;
    extern "kernel32" fn GetStdHandle(which: DWORD) callconv(.winapi) ?HANDLE;
    extern "kernel32" fn SetHandleInformation(h: HANDLE, mask: DWORD, flags: DWORD) callconv(.winapi) BOOL;
    extern "kernel32" fn SetConsoleCtrlHandler(handler: ?*const fn (DWORD) callconv(.winapi) BOOL, add: BOOL) callconv(.winapi) BOOL;
    extern "kernel32" fn CreateJobObjectW(attrs: ?*anyopaque, name: ?[*:0]const u16) callconv(.winapi) ?HANDLE;
    extern "kernel32" fn SetInformationJobObject(job: HANDLE, class: c_int, info: *anyopaque, len: DWORD) callconv(.winapi) BOOL;
    extern "kernel32" fn AssignProcessToJobObject(job: HANDLE, process: HANDLE) callconv(.winapi) BOOL;
    extern "kernel32" fn CreateProcessW(app: ?[*:0]const u16, cmd: ?[*:0]u16, pattrs: ?*anyopaque, tattrs: ?*anyopaque, inherit: BOOL, flags: DWORD, env: ?*anyopaque, dir: ?[*:0]const u16, si: *STARTUPINFOW, pi: *PROCESS_INFORMATION) callconv(.winapi) BOOL;
    extern "kernel32" fn ResumeThread(thread: HANDLE) callconv(.winapi) DWORD;
    extern "kernel32" fn WaitForSingleObject(h: HANDLE, ms: DWORD) callconv(.winapi) DWORD;
    extern "kernel32" fn GetExitCodeProcess(h: HANDLE, code: *DWORD) callconv(.winapi) BOOL;
    extern "kernel32" fn GetLastError() callconv(.winapi) DWORD;
    extern "kernel32" fn WriteFile(h: HANDLE, buf: [*]const u8, n: DWORD, written: ?*DWORD, overlapped: ?*anyopaque) callconv(.winapi) BOOL;
    extern "kernel32" fn ExitProcess(code: DWORD) callconv(.winapi) noreturn;
};

/// The longest path Windows takes (32,767 UTF-16 units) and a NUL.
const max_path = 32768;
var module_buf: [max_path]u16 = undefined;
var long_buf: [max_path]u16 = undefined;
var busybox_buf: [max_path]u16 = undefined;
var cmd_buf: [max_path]u16 = undefined;

pub fn main() noreturn {
    if (builtin.os.tag != .windows) @compileError("the applet launcher is a Windows program");
    const n = win.GetModuleFileNameW(null, &module_buf, max_path);
    if (n == 0 or n >= max_path) die("cannot read its own file name", win.GetLastError());
    module_buf[n] = 0;
    const started = module_buf[0..n];
    // its long name, for the applet's name only: started by its 8.3 short
    // name, it still knows its applet
    const ln = win.GetLongPathNameW(module_buf[0..n :0], &long_buf, max_path);
    const long: []const u16 = if (ln > 0 and ln < max_path) long_buf[0..ln] else started;
    var name_buf: [64]u8 = undefined;
    const name = nameOf(&name_buf, long) orelse die("its file name names no applet", 0);
    const applet = appletFor(name);

    // busybox.exe beside it, by the path it was started by: R starts the
    // tools by 8.3 paths when R_HOME has spaces, and the long form can
    // pass MAX_PATH where that one does not (final review W2)
    const busybox = busyboxPath(&busybox_buf, started) orelse die("its file name has no directory, or its directory's name is too long", 0);

    const own = win.GetCommandLineW();
    const cmd = commandLine(&cmd_buf, busybox, applet, tail(mem.span(own))) orelse die("its command line is too long", 0);

    // busybox gets this process's standard handles, inheritable
    var si: STARTUPINFOW = .{ .cb = @sizeOf(STARTUPINFOW), .dwFlags = 0x100 }; // STARTF_USESTDHANDLES
    const std_ids = [3]DWORD{ @bitCast(@as(i32, -10)), @bitCast(@as(i32, -11)), @bitCast(@as(i32, -12)) };
    const slots = [3]*?HANDLE{ &si.hStdInput, &si.hStdOutput, &si.hStdError };
    for (std_ids, slots) |id, slot| {
        const h = win.GetStdHandle(id);
        if (h) |handle| {
            if (@intFromPtr(handle) != std.math.maxInt(usize)) _ = win.SetHandleInformation(handle, 1, 1); // HANDLE_FLAG_INHERIT
        }
        slot.* = h;
    }
    // Ctrl+C: busybox, on the same console, gets it and exits; wait for it.
    // A handler, not NULL, whose ignore flag busybox would inherit
    _ = win.SetConsoleCtrlHandler(&ignoreCtrl, 1);
    const job = win.CreateJobObjectW(null, null);
    if (job) |j| {
        var info: JOBOBJECT_EXTENDED_LIMIT_INFORMATION = .{ .LimitFlags = 0x2000 | 0x1000 }; // KILL_ON_JOB_CLOSE, SILENT_BREAKAWAY_OK
        _ = win.SetInformationJobObject(j, 9, &info, @sizeOf(JOBOBJECT_EXTENDED_LIMIT_INFORMATION)); // JobObjectExtendedLimitInformation
    }
    var pi: PROCESS_INFORMATION = undefined;
    // CREATE_SUSPENDED until it is in the job (Windows 8 and later nest jobs;
    // where that fails it runs without one)
    if (win.CreateProcessW(busybox.ptr, cmd.ptr, null, null, 1, 0x4, null, null, &si, &pi) == 0)
        die("cannot start busybox.exe beside it", win.GetLastError());
    if (job) |j| _ = win.AssignProcessToJobObject(j, pi.hProcess);
    _ = win.ResumeThread(pi.hThread);
    _ = win.WaitForSingleObject(pi.hProcess, 0xffffffff);
    var code: DWORD = 0;
    if (win.GetExitCodeProcess(pi.hProcess, &code) == 0) die("cannot read busybox's exit code", win.GetLastError());
    win.ExitProcess(code);
}

/// The launcher's console control handler: every event (Ctrl+C,
/// Ctrl+Break, close) is handled by doing nothing, so the launcher waits
/// for busybox, which gets the same event and decides.
fn ignoreCtrl(_: DWORD) callconv(.winapi) BOOL {
    return 1;
}

/// "<what> (Windows error <n>)" on standard error, exit 127: the shell's
/// "cannot run" code.
fn die(comptime what: []const u8, err: DWORD) noreturn {
    var buf: [256]u8 = undefined;
    const msg = std.fmt.bufPrint(&buf, "r-zig applet launcher: " ++ what ++ " (Windows error {d})\r\n", .{err}) catch "r-zig applet launcher: error\r\n";
    if (win.GetStdHandle(@bitCast(@as(i32, -12)))) |h| _ = win.WriteFile(h, msg.ptr, @intCast(msg.len), null, null);
    win.ExitProcess(127);
}

// --- tests (any host) ------------------------------------------------------

const L = std.unicode.utf8ToUtf16LeStringLiteral;

test "nameOf: the long name, less .exe, lower case" {
    var buf: [64]u8 = undefined;
    try std.testing.expectEqualStrings("seq", nameOf(&buf, L("C:\\r\\usr\\bin\\seq.exe")).?);
    try std.testing.expectEqualStrings("gawk", nameOf(&buf, L("C:/r/usr/bin/GAWK.EXE")).?);
    try std.testing.expectEqualStrings("[", nameOf(&buf, L("\\\\?\\C:\\r\\[.exe")).?);
    try std.testing.expectEqualStrings("sha384sum", nameOf(&buf, L("sha384sum")).?);
    try std.testing.expect(nameOf(&buf, L("C:\\r\\.exe")) == null);
    try std.testing.expect(nameOf(&buf, L("C:\\r\\\u{4e2d}.exe")) == null);
}

test "appletFor: aliases, else the name" {
    try std.testing.expectEqualStrings("awk", appletFor("gawk"));
    try std.testing.expectEqualStrings("seq", appletFor("seq"));
}

test "tail: the command line after argv[0], unchanged" {
    try std.testing.expectEqualSlices(u16, L("3"), tail(L("seq 3")));
    try std.testing.expectEqualSlices(u16, L("-c %s \"a b\""), tail(L("\"C:\\Program Files\\r\\stat.exe\"  -c %s \"a b\"")));
    try std.testing.expectEqualSlices(u16, L(""), tail(L("nproc")));
    try std.testing.expectEqualSlices(u16, L(""), tail(L("\"C:\\a b\\nproc.exe\"")));
    try std.testing.expectEqualSlices(u16, L("'{print $1}' f"), tail(L("C:\\R\\gawk.exe\t'{print $1}' f")));
    // an unterminated quote: all of it is argv[0]
    try std.testing.expectEqualSlices(u16, L(""), tail(L("\"C:\\a b\\seq.exe 3")));
    // quotes inside argv[0], as the C runtime reads them (final review W6)
    try std.testing.expectEqualSlices(u16, L("3"), tail(L("C:\\a\"b c\"\\seq.exe 3")));
    try std.testing.expectEqualSlices(u16, L("-f \"x y\""), tail(L("\"C:\\a b\"\\rm.exe -f \"x y\"")));
    try std.testing.expectEqualSlices(u16, L("1  2"), tail(L("C:\\r\\\"seq\".exe \t 1  2")));
}

test "busyboxPath: beside the launcher, by the path it was started by (final review W2)" {
    var buf: [64]u16 = undefined;
    try std.testing.expectEqualSlices(u16, L("C:\\PROGRA~1\\R\\usr\\bin\\busybox.exe"), busyboxPath(&buf, L("C:\\PROGRA~1\\R\\usr\\bin\\rm.exe")).?);
    try std.testing.expectEqualSlices(u16, L("\\\\?\\C:\\r\\busybox.exe"), busyboxPath(&buf, L("\\\\?\\C:\\r\\seq.exe")).?);
    try std.testing.expect(busyboxPath(&buf, L("rm.exe")) == null);
    var small: [12]u16 = undefined;
    try std.testing.expect(busyboxPath(&small, L("C:\\r\\rm.exe")) == null);
}

test "commandLine: busybox quoted, the applet, the rest as it came" {
    var buf: [128]u16 = undefined;
    try std.testing.expectEqualSlices(u16, L("\"C:\\r\\busybox.exe\" awk '{print $1}' \"a b\""), commandLine(&buf, L("C:\\r\\busybox.exe"), "awk", L("'{print $1}' \"a b\"")).?);
    try std.testing.expectEqualSlices(u16, L("\"C:\\r\\busybox.exe\" nproc"), commandLine(&buf, L("C:\\r\\busybox.exe"), "nproc", L("")).?);
    var small: [8]u16 = undefined;
    try std.testing.expect(commandLine(&small, L("C:\\r\\busybox.exe"), "nproc", L("")) == null);
}
