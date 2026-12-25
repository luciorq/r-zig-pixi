//! The applets' shared ground: the context every applet runs in, and the
//! table's entry type. An applet is `pub fn run(ctx: *Ctx, args: []const
//! []const u8) anyerror!u8`: `args` without the applet's own name, the
//! result its exit status. It reads `ctx.in`, writes `ctx.out` and
//! `ctx.err`, and names files relative to `ctx.cwd`, never the process's
//! own stdin, stdout, stderr or working directory: the shell runs applets
//! in its own process with redirections and a directory of its own, and
//! the tests (casetest.zig) run them on buffers in a temporary directory.
//! std only.
const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;
const Allocator = std.mem.Allocator;

pub const Run = *const fn (ctx: *Ctx, args: []const []const u8) anyerror!u8;

/// One name of the table (table.zig).
pub const Entry = struct { name: []const u8, run: Run };

pub const Ctx = struct {
    io: Io,
    /// Lives as long as the applet's run; nothing needs freeing.
    arena: Allocator,
    env: *const std.process.Environ.Map,
    /// The name the applet was called by, for its messages.
    name: []const u8,
    in: *Io.Reader,
    out: *Io.Writer,
    err: *Io.Writer,
    cwd: Io.Dir,
    /// Every applet, for the ones that run others (sh, xargs, env, find).
    table: []const Entry = &.{},
    /// The words that start this program again with an applet's name next
    /// (`{"/path/applets"}`, or rzig's own path): a shell script started by
    /// the shell then runs as a process of its own, by this program and not
    /// by the host's /bin/sh. Null on buffers (the tests): scripts run inside
    /// the shell's process there.
    self: ?[]const []const u8 = null,

    /// `name: message` and a newline on err.
    pub fn warn(ctx: *Ctx, comptime fmt: []const u8, args: anytype) void {
        ctx.err.print("{s}: " ++ fmt ++ "\n", .{ctx.name} ++ args) catch {};
    }

    /// A message, and exit status 1.
    pub fn fail(ctx: *Ctx, comptime fmt: []const u8, args: anytype) u8 {
        ctx.warn(fmt, args);
        return 1;
    }

    /// A message, and exit status 2: a command line the applet does not
    /// take (an unknown option, a missing operand), as rzig's patch and ar.
    pub fn usage(ctx: *Ctx, comptime fmt: []const u8, args: anytype) u8 {
        ctx.warn(fmt, args);
        return 2;
    }

    /// The whole of a file, or of `ctx.in` for `-`.
    pub fn readAll(ctx: *Ctx, path: []const u8) ![]u8 {
        if (std.mem.eql(u8, path, "-")) return ctx.in.allocRemaining(ctx.arena, .unlimited);
        return ctx.cwd.readFileAlloc(ctx.io, ctx.operand(path), ctx.arena, .unlimited);
    }

    /// The name to hand to the OS for a file operand that is opened, read, tested
    /// or changed: `devName`, and on Windows MSYS2's `.exe` rule (`prog` is
    /// `prog.exe` when nothing is called `prog`; fsmode.exeFile). A tool that prints
    /// the operand prints the name it was given, not this.
    pub fn operand(ctx: *Ctx, name: []const u8) []const u8 {
        return ctx.exe(devName(name));
    }

    /// Only the `.exe` rule of `operand`, for a path that is not `/dev/null`.
    pub fn exe(ctx: *Ctx, path: []const u8) []const u8 {
        return @import("fsmode.zig").exePath(ctx.io, ctx.arena, ctx.cwd, path);
    }

    /// The applet of this name in the table. On Windows `/bin/NAME` and
    /// `/usr/bin/NAME` name it too (`binName`), unless the drive has a program
    /// of that path: a real file comes first, for env, xargs, timeout and
    /// find's -exec as for the shell.
    pub fn find(ctx: *const Ctx, name: []const u8) ?Entry {
        for (ctx.table) |e| if (std.mem.eql(u8, e.name, name)) return e;
        if (builtin.os.tag == .windows) if (binName(name)) |n| {
            if (ctx.programFile(name)) return null;
            for (ctx.table) |e| if (std.mem.eql(u8, e.name, n)) return e;
        };
        return null;
    }

    /// Whether `path`, or `path` with an extension a program has, is a file.
    fn programFile(ctx: *const Ctx, path: []const u8) bool {
        var buf: [512]u8 = undefined;
        inline for (.{ "", ".exe", ".com", ".bat", ".cmd" }) |ext| {
            const p = std.fmt.bufPrint(&buf, "{s}{s}", .{ path, ext }) catch return false;
            if (ctx.cwd.statFile(ctx.io, p, .{})) |st| {
                if (st.kind == .file) return true;
            } else |_| {}
        }
        return false;
    }
};

/// NAME of a command written `/bin/NAME`, `/usr/bin/NAME`, `/sbin/NAME` or
/// `/usr/sbin/NAME` (exactly: no other directory, no `..`, no extension rule);
/// null for any other text. Windows has no such directories, and a script
/// written for unix names its tools so (a recipe's `/usr/bin/find . | xargs
/// sed`, `/bin/sh -c`): there the name is the applet NAME, as in busybox for
/// Windows; MSYS2 has the files. Only a command is read so: `test -x
/// /usr/bin/find` and `cat /bin/sh` find no file. Pure, tested on every OS.
pub fn binName(name: []const u8) ?[]const u8 {
    inline for (.{ "/usr/bin/", "/bin/", "/usr/sbin/", "/sbin/" }) |dir| {
        if (std.mem.startsWith(u8, name, dir)) {
            const rest = name[dir.len..];
            if (rest.len == 0 or std.mem.indexOfAny(u8, rest, "/\\") != null) return null;
            return rest;
        }
    }
    return null;
}

test "binName: the four unix tool directories, nothing else" {
    const t = std.testing;
    try t.expectEqualStrings("find", binName("/usr/bin/find").?);
    try t.expectEqualStrings("sh", binName("/bin/sh").?);
    try t.expectEqualStrings("cat", binName("/sbin/cat").?);
    try t.expectEqualStrings("cat", binName("/usr/sbin/cat").?);
    try t.expectEqualStrings("find.exe", binName("/usr/bin/find.exe").?); // no applet has that name
    for ([_][]const u8{ "find", "/usr/local/bin/find", "/usr/bin/", "/usr/bin/../bin/cat", "usr/bin/find", "/usr/bin/a/b", "/usr/bin/a\\b", "\\usr\\bin\\cat", "/c/usr/bin/find", "/bin", "" }) |n| {
        try t.expect(binName(n) == null);
    }
}

/// The name to hand to the OS for a file operand: Windows has no /dev/null, and
/// the name means its NUL device there; any other name is returned as it is.
pub fn devName(name: []const u8) []const u8 {
    if (builtin.os.tag == .windows and std.mem.eql(u8, name, "/dev/null")) return "\\\\.\\NUL";
    return name;
}

/// The text a POSIX tool prints for an error (strerror's, for the errors
/// file operations give); the error's own name for any other.
pub fn errText(err: anyerror) []const u8 {
    return switch (err) {
        error.FileNotFound => "No such file or directory",
        error.AccessDenied, error.PermissionDenied => "Permission denied",
        error.IsDir => "Is a directory",
        error.NotDir => "Not a directory",
        error.PathAlreadyExists => "File exists",
        error.DirNotEmpty => "Directory not empty",
        error.NameTooLong => "File name too long",
        error.SymLinkLoop => "Too many levels of symbolic links",
        error.NoSpaceLeft => "No space left on device",
        error.ReadOnlyFileSystem => "Read-only file system",
        error.FileBusy => "Device or resource busy",
        error.CrossDevice => "Invalid cross-device link",
        error.BrokenPipe => "Broken pipe",
        // Windows: a name with `*`, `?` or `<` ... cannot be a file there (a glob that matched nothing is such a name)
        error.BadPathName => if (builtin.os.tag == .windows) "No such file or directory" else @errorName(err),
        else => @errorName(err),
    };
}

/// A path's last component without directory, and on Windows without
/// `.exe`: the name an applet was called by.
pub fn toolName(path: []const u8) []const u8 {
    return toolNameOs(path, builtin.os.tag == .windows);
}

/// `toolName` for either kind of system (so that every OS tests the Windows
/// rule): on Windows both separators and any case of `.exe` count.
pub fn toolNameOs(path: []const u8, windows: bool) []const u8 {
    var base = path;
    if (std.mem.lastIndexOfAny(u8, base, if (windows) "/\\" else "/")) |i| base = base[i + 1 ..];
    if (windows and base.len > 4 and std.ascii.eqlIgnoreCase(base[base.len - 4 ..], ".exe")) base = base[0 .. base.len - 4];
    return base;
}

/// The applet's name for the program's own `argv[0]`. On Windows (`windows`) the
/// name is compared without case (`CP.EXE`, `Cp.exe` and `cp` are `cp`), and
/// the 8.3 short name R starts a tool by (`SHA512~1.EXE`: a name with a `~`, which
/// no applet has) is the name of the running program's own long file name,
/// `long_module` (the system's GetLongPathName of the module's path), that is
/// `sha512sum` for `...\sha512sum.exe`. Elsewhere the name is `toolName`'s.
pub fn nameFor(arena: Allocator, argv0: []const u8, windows: bool, long_module: ?[]const u8) Allocator.Error![]const u8 {
    var base = toolNameOs(argv0, windows);
    if (!windows) return base;
    if (std.mem.indexOfScalar(u8, base, '~') != null) {
        if (long_module) |m| base = toolNameOs(m, true);
    }
    return std.ascii.allocLowerString(arena, base);
}

/// Windows: the long file name of the running program (a short `PROG~1.EXE` path
/// spelled out), or null when the system cannot say. Elsewhere always null.
pub fn longModuleName(io: Io, arena: Allocator) ?[]const u8 {
    if (builtin.os.tag != .windows) return null;
    const GetLongPathNameW = struct {
        extern "kernel32" fn GetLongPathNameW(short: [*:0]const u16, long: ?[*]u16, cch: u32) callconv(.winapi) u32;
    }.GetLongPathNameW;
    const exe = std.process.executablePathAlloc(io, arena) catch return null;
    const w = std.unicode.wtf8ToWtf16LeAllocZ(arena, exe) catch return null;
    const buf = arena.alloc(u16, 32768) catch return null;
    const n = GetLongPathNameW(w.ptr, buf.ptr, @intCast(buf.len));
    if (n == 0 or n >= buf.len) return null;
    return std.unicode.wtf16LeToWtf8Alloc(arena, buf[0..n]) catch null;
}

/// The process's standard stream `f` (Io.File's stdin(), stdout() or
/// stderr()) marked as std must use it. Windows: a handle opened for
/// asynchronous I/O (an MSYS2 pipe: Git bash's `|`) answers a read or a
/// write it cannot finish at once with STATUS_PENDING. std's blocking
/// path (zig 0.17, std/Io/Threaded.zig) takes that for unreachable and
/// panics; its nonblocking path waits for the operation's end. A
/// contract run's `Rscript ... | tee` made the install log `cat` printed
/// for install.packages(Ncpus > 1) such a write, larger than the pipe's
/// buffer: "panic: reached unreachable code", make's target failed and
/// R called the installed package failed (build 20's VM run). A handle
/// the system cannot say this of stays as it is. Elsewhere `f`.
pub fn stdStream(f: Io.File) Io.File {
    if (builtin.os.tag != .windows) return f;
    const w = std.os.windows;
    var iosb: w.IO_STATUS_BLOCK = undefined;
    var info: w.FILE.MODE.INFORMATION = undefined;
    const status = w.ntdll.NtQueryInformationFile(f.handle, &iosb, &info, @sizeOf(w.FILE.MODE.INFORMATION), .Mode);
    if (status != .SUCCESS) return f;
    var g = f;
    g.flags.nonblocking = info.Mode.IO == .ASYNCHRONOUS;
    return g;
}

test "Windows: stdStream, an asynchronous pipe read and written past its buffer" {
    if (builtin.os.tag != .windows) return error.SkipZigTest;
    const w = std.os.windows;
    const k32 = struct {
        extern "kernel32" fn CreateNamedPipeW(name: [*:0]const u16, open_mode: u32, pipe_mode: u32, instances: u32, out_size: u32, in_size: u32, timeout: u32, sa: ?*anyopaque) callconv(.winapi) w.HANDLE;
        extern "kernel32" fn CreateFileW(name: [*:0]const u16, access: u32, share: u32, sa: ?*anyopaque, disposition: u32, flags: u32, template: ?w.HANDLE) callconv(.winapi) w.HANDLE;
    };
    const overlapped: u32 = 0x40000000; // FILE_FLAG_OVERLAPPED, as MSYS2 opens both ends
    const io = std.testing.io;
    var name8: [64]u8 = undefined;
    const name = try std.fmt.bufPrint(&name8, "\\\\.\\pipe\\rzig-stdstream-{d}", .{w.GetCurrentProcessId()});
    var name16: [64:0]u16 = undefined;
    const len = try std.unicode.utf8ToUtf16Le(&name16, name);
    name16[len] = 0;
    // a 4 KiB pipe: read end inbound, write end GENERIC_WRITE, OPEN_EXISTING
    const rh = k32.CreateNamedPipeW(name16[0..len :0], 0x1 | overlapped, 0, 1, 4096, 4096, 0, null);
    if (rh == w.INVALID_HANDLE_VALUE) return error.CreateNamedPipe;
    const wh = k32.CreateFileW(name16[0..len :0], 0x40000000, 0, null, 3, overlapped, null);
    if (wh == w.INVALID_HANDLE_VALUE) return error.CreateFile;
    const rf = stdStream(.{ .handle = rh, .flags = .{ .nonblocking = false } });
    const wf = stdStream(.{ .handle = wh, .flags = .{ .nonblocking = false } });
    try std.testing.expect(rf.flags.nonblocking and wf.flags.nonblocking);
    const data = try std.testing.allocator.alloc(u8, 1 << 20);
    defer std.testing.allocator.free(data);
    for (data, 0..) |*b, i| b.* = @truncate(i *% 7 +% i / 4096);
    const Writer = struct {
        fn run(f: Io.File, bytes: []const u8) void {
            var buf: [65536]u8 = undefined;
            var fw = f.writerStreaming(std.testing.io, &buf);
            fw.interface.writeAll(bytes) catch {};
            fw.interface.flush() catch {};
            f.close(std.testing.io);
        }
    };
    const t = try std.Thread.spawn(.{}, Writer.run, .{ wf, data });
    var rbuf: [65536]u8 = undefined;
    var fr = rf.readerStreaming(io, &rbuf);
    const got = try fr.interface.allocRemaining(std.testing.allocator, .unlimited);
    defer std.testing.allocator.free(got);
    t.join();
    rf.close(io);
    try std.testing.expectEqualSlices(u8, data, got);
    // a file opened by std is synchronous: blocking, as before
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const f = try tmp.dir.createFile(io, "f", .{});
    defer f.close(io);
    try std.testing.expect(!stdStream(f).flags.nonblocking);
}

test "errText, toolName" {
    try std.testing.expectEqualStrings("No such file or directory", errText(error.FileNotFound));
    try std.testing.expectEqualStrings("Unexpected", errText(error.Unexpected));
    try std.testing.expectEqualStrings("cat", toolName("/usr/bin/cat"));
    try std.testing.expectEqualStrings("cat", toolName("cat"));
}

test "nameFor: a name by its short form, and in any case (Windows rules, tested everywhere)" {
    const t = std.testing;
    var arena_state: std.heap.ArenaAllocator = .init(t.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const long = "C:\\Users\\x\\rzig bin\\sha512sum.exe";
    // each: argv[0], the long module name, the name
    const table = [_][3][]const u8{
        .{ "SHA512~1.EXE", long, "sha512sum" },
        .{ "sha512~1.exe", long, "sha512sum" },
        .{ "C:\\PROGRA~1\\RZIG\\SHA256~1.EXE", "C:\\Program Files\\rzig\\sha256sum.exe", "sha256sum" },
        .{ "SHA512~1", long, "sha512sum" },
        .{ "CP.EXE", long, "cp" },
        .{ "Cp.exe", long, "cp" },
        .{ "cP.ExE", long, "cp" },
        .{ "cp", long, "cp" },
        .{ "CP", long, "cp" },
        .{ "C:\\bin\\LS.EXE", long, "ls" },
        .{ "C:/bin/Sha1sum.Exe", long, "sha1sum" },
        .{ "sha1sum.exe", long, "sha1sum" },
        .{ "applets.exe", long, "applets" },
        .{ "BASH.EXE", long, "bash" },
        .{ "SH.EXE", long, "sh" },
    };
    for (table) |c| try t.expectEqualStrings(c[2], try nameFor(arena, c[0], true, c[1]));
    // no long name known: the short one, lower case
    try t.expectEqualStrings("sha512~1", try nameFor(arena, "SHA512~1.EXE", true, null));
    // elsewhere nothing changes: case counts, a ~ is part of a name
    try t.expectEqualStrings("SHA512~1.EXE", try nameFor(arena, "/bin/SHA512~1.EXE", false, long));
    try t.expectEqualStrings("CP.EXE", try nameFor(arena, "CP.EXE", false, null));
    try t.expectEqualStrings("cp", try nameFor(arena, "/usr/bin/cp", false, null));
    try t.expectEqualStrings("a\\b", try nameFor(arena, "a\\b", false, null));
    try t.expectEqualStrings("CP.exe", toolNameOs("/x/CP.exe", false));
    try t.expectEqualStrings("CP", toolNameOs("C:\\x\\CP.exe", true));
}

test "Windows: /dev/null is the NUL device, read and written" {
    if (builtin.os.tag != .windows) return error.SkipZigTest;
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try std.testing.expectEqualStrings("\\\\.\\NUL", devName("/dev/null"));
    try std.testing.expectEqualStrings("/dev/nul", devName("/dev/nul"));
    const data = try tmp.dir.readFileAlloc(io, devName("/dev/null"), std.testing.allocator, .unlimited);
    defer std.testing.allocator.free(data);
    try std.testing.expectEqual(@as(usize, 0), data.len);
    const f = try tmp.dir.createFile(io, devName("/dev/null"), .{});
    defer f.close(io);
    try f.writeStreamingAll(io, "gone");
}
