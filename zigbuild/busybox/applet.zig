//! r-zig's applet launcher (b15 decisions ND-D3 a, ND-D6 a; build 20:
//! rzig's applets in place of busybox-w32's): one small exe, copied into
//! the build tools' usr/bin under each name of kit.tsv's `launcher` row,
//! rzig's applets (zigbuild/tools/rzig/applets) but sh and bash, which
//! are rzig itself there, and of its `archivers` row (`busybox_tools`),
//! which busybox-w32 keeps. Inside rzig's sh every applet runs by name
//! without a file; a program that starts one itself (GNU make's recipe
//! line without a metacharacter, R's system2(), cmake's execute_process:
//! CreateProcess) needs a file named so. A copy of rzig per name costs
//! 4.3 MB (82 names: 336 MB, and a wheel's zip compresses each copy
//! alone); this costs a few KB.
//!
//! Started as <name>.exe, it starts the program beside it as
//!   "<dir>\sh.exe" --rzig-applet <name> <the rest of its command line>
//! or, for a name of `busybox_tools`,
//!   "<dir>\busybox.exe" <name> <the rest of its command line>
//! where <dir> is its directory as it was started (an 8.3 path stays one:
//! its long form can pass MAX_PATH where that does not, final review W2),
//! <name> is its long name (R starts a program by its 8.3 short name,
//! b14-review F-C11), and the rest is its command line after argv[0] (as
//! the C runtime ends argv[0], final review W6), as it came: nothing is
//! unquoted or quoted again, so the program parses the same arguments.
//! rzig's `--rzig-applet NAME` runs the applet NAME whatever rzig is
//! called (zigbuild/tools/rzig/applets/main.zig). It waits, and exits
//! with the program's exit code. Ctrl+C reaches the program (one
//! console); the launcher ignores it with a handler that returns TRUE and
//! waits. Not with a NULL handler: Windows passes that "ignore Ctrl+C"
//! flag on to the processes it starts, and the program would ignore
//! Ctrl+C too (Python's py launcher and uv's trampoline use a handler for
//! this reason; b15-native review R3). The program is in a job that ends
//! with the launcher, so a killed launcher (make interrupted) leaves no
//! process behind; its own children break away
//! (JOB_OBJECT_LIMIT_SILENT_BREAKAWAY_OK, as Python's and uv's launchers
//! do).
//!
//! std only, Windows' kernel32 only; built by zigbuild/busybox/build.zig
//! (the `applet` artifact), which needs no busybox source for it. The
//! pure parts (the name, the program, the command line) are tested on any
//! host (toolchain-test).
const std = @import("std");
const builtin = @import("builtin");
const mem = std.mem;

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

/// The names busybox-w32 keeps (kit.tsv's `archivers` row; the toolchain
/// test holds the two to each other): rzig's applets have no tar, gzip,
/// unzip, xz or patch.
pub const busybox_tools = [_][]const u8{ "tar", "gzip", "gunzip", "zcat", "uncompress", "xz", "unzip", "patch" };

/// The program a launcher named `name` starts beside it: busybox.exe for
/// a name of `busybox_tools`, else sh.exe, which is rzig, with
/// `--rzig-applet` (rzig's word for "run the applet NAME",
/// applets/main.zig's `flag`).
pub const Program = enum {
    rzig,
    busybox,

    pub fn of(name: []const u8) Program {
        for (busybox_tools) |t| if (mem.eql(u8, t, name)) return .busybox;
        return .rzig;
    }

    fn file(p: Program) []const u16 {
        return switch (p) {
            .rzig => std.unicode.utf8ToUtf16LeStringLiteral("\\sh.exe"),
            .busybox => std.unicode.utf8ToUtf16LeStringLiteral("\\busybox.exe"),
        };
    }

    fn words(p: Program) []const u8 {
        return switch (p) {
            .rzig => "--rzig-applet ",
            .busybox => "",
        };
    }
};

/// `<the directory of started>\<the program's file>` in `buf`,
/// NUL-terminated: started is the launcher's path as GetModuleFileNameW
/// gives it, the path it was started by (an 8.3 one stays one). null when
/// it names no directory or the buffer cannot hold the result.
pub fn programPath(buf: []u16, started: []const u16, program: Program) ?[:0]u16 {
    const exe = program.file();
    const n = mem.lastIndexOfScalar(u16, started, '\\') orelse return null;
    if (n + exe.len + 1 > buf.len) return null;
    @memcpy(buf[0..n], started[0..n]);
    @memcpy(buf[n..][0..exe.len], exe);
    buf[n + exe.len] = 0;
    return buf[0 .. n + exe.len :0];
}

/// `"<path>" <the program's words><applet>`, then ` <rest>` when there is
/// a rest; the buffer must hold it and a NUL.
pub fn commandLine(buf: []u16, program: Program, path: []const u16, applet: []const u8, rest: []const u16) ?[:0]u16 {
    const words = program.words();
    const n = 1 + path.len + 2 + words.len + applet.len + (if (rest.len > 0) 1 + rest.len else 0);
    if (n + 1 > buf.len) return null;
    var i: usize = 0;
    buf[i] = '"';
    i += 1;
    @memcpy(buf[i..][0..path.len], path);
    i += path.len;
    buf[i] = '"';
    buf[i + 1] = ' ';
    i += 2;
    for (words) |c| {
        buf[i] = c;
        i += 1;
    }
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
var program_buf: [max_path]u16 = undefined;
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
    const applet = nameOf(&name_buf, long) orelse die("its file name names no applet", 0);

    // sh.exe (rzig) or busybox.exe beside it, by the path it was started
    // by: R starts the tools by 8.3 paths when R_HOME has spaces, and the
    // long form can pass MAX_PATH where that one does not (final review W2)
    const program = Program.of(applet);
    const path = programPath(&program_buf, started, program) orelse die("its file name has no directory, or its directory's name is too long", 0);

    const own = win.GetCommandLineW();
    const cmd = commandLine(&cmd_buf, program, path, applet, tail(mem.span(own))) orelse die("its command line is too long", 0);

    // the program gets this process's standard handles, inheritable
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
    // Ctrl+C: the program, on the same console, gets it and exits; wait
    // for it. A handler, not NULL, whose ignore flag it would inherit
    _ = win.SetConsoleCtrlHandler(&ignoreCtrl, 1);
    const job = win.CreateJobObjectW(null, null);
    if (job) |j| {
        var info: JOBOBJECT_EXTENDED_LIMIT_INFORMATION = .{ .LimitFlags = 0x2000 | 0x1000 }; // KILL_ON_JOB_CLOSE, SILENT_BREAKAWAY_OK
        _ = win.SetInformationJobObject(j, 9, &info, @sizeOf(JOBOBJECT_EXTENDED_LIMIT_INFORMATION)); // JobObjectExtendedLimitInformation
    }
    var pi: PROCESS_INFORMATION = undefined;
    // CREATE_SUSPENDED until it is in the job (Windows 8 and later nest jobs;
    // where that fails it runs without one)
    if (win.CreateProcessW(path.ptr, cmd.ptr, null, null, 1, 0x4, null, null, &si, &pi) == 0)
        die("cannot start sh.exe or busybox.exe beside it", win.GetLastError());
    if (job) |j| _ = win.AssignProcessToJobObject(j, pi.hProcess);
    _ = win.ResumeThread(pi.hThread);
    _ = win.WaitForSingleObject(pi.hProcess, 0xffffffff);
    var code: DWORD = 0;
    if (win.GetExitCodeProcess(pi.hProcess, &code) == 0) die("cannot read the program's exit code", win.GetLastError());
    win.ExitProcess(code);
}

/// The launcher's console control handler: every event (Ctrl+C,
/// Ctrl+Break, close) is handled by doing nothing, so the launcher waits
/// for the program, which gets the same event and decides.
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

test "Program: busybox.exe for busybox_tools, else rzig's sh.exe" {
    try std.testing.expectEqual(Program.busybox, Program.of("tar"));
    try std.testing.expectEqual(Program.busybox, Program.of("patch"));
    try std.testing.expectEqual(Program.rzig, Program.of("sed"));
    try std.testing.expectEqual(Program.rzig, Program.of("gawk"));
    try std.testing.expectEqual(Program.rzig, Program.of("["));
}

test "programPath: beside the launcher, by the path it was started by (final review W2)" {
    var buf: [64]u16 = undefined;
    try std.testing.expectEqualSlices(u16, L("C:\\PROGRA~1\\R\\usr\\bin\\sh.exe"), programPath(&buf, L("C:\\PROGRA~1\\R\\usr\\bin\\rm.exe"), .rzig).?);
    try std.testing.expectEqualSlices(u16, L("C:\\PROGRA~1\\R\\usr\\bin\\busybox.exe"), programPath(&buf, L("C:\\PROGRA~1\\R\\usr\\bin\\tar.exe"), .busybox).?);
    try std.testing.expectEqualSlices(u16, L("\\\\?\\C:\\r\\sh.exe"), programPath(&buf, L("\\\\?\\C:\\r\\seq.exe"), .rzig).?);
    try std.testing.expect(programPath(&buf, L("rm.exe"), .rzig) == null);
    var small: [10]u16 = undefined;
    try std.testing.expect(programPath(&small, L("C:\\r\\rm.exe"), .rzig) == null);
}

test "commandLine: the program quoted, its words and the applet, the rest as it came" {
    var buf: [128]u16 = undefined;
    try std.testing.expectEqualSlices(u16, L("\"C:\\r\\sh.exe\" --rzig-applet gawk '{print $1}' \"a b\""), commandLine(&buf, .rzig, L("C:\\r\\sh.exe"), "gawk", L("'{print $1}' \"a b\"")).?);
    try std.testing.expectEqualSlices(u16, L("\"C:\\r\\sh.exe\" --rzig-applet nproc"), commandLine(&buf, .rzig, L("C:\\r\\sh.exe"), "nproc", L("")).?);
    try std.testing.expectEqualSlices(u16, L("\"C:\\r\\busybox.exe\" tar -xf \"a b.tar\""), commandLine(&buf, .busybox, L("C:\\r\\busybox.exe"), "tar", L("-xf \"a b.tar\"")).?);
    var small: [24]u16 = undefined;
    try std.testing.expect(commandLine(&small, .rzig, L("C:\\r\\sh.exe"), "nproc", L("")) == null);
}
