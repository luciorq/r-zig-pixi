//! census: which host programs and files a build or an R session uses,
//! and whether the allowed-host table (census-hosts.tsv) allows each.
//! Report-only (w18 G1): it measures, nothing fails on its findings.
//!
//!   census trace -o <log> -- <program> [<arg>...]
//!   census report --table <tsv> --phase <phase> --os <os>
//!                 [--kit <kit.tsv>] [--root <name>=<dir>]... <log>...
//!   census posix <kit.tsv>
//!   <program> [<arg>...]   (a copy or link of census named <program>)
//!
//! trace (linux): runs the program under ptrace, following every fork,
//! vfork and clone, and writes one line per execve, execveat, open,
//! openat and openat2, entry and result, to <log>:
//!   <pid> TAB exec|open TAB <result> TAB <path> TAB <detail>
//! and one per new process or thread, `<pid> TAB fork TAB <new pid>`.
//! <result> is 0 or more on success, -<errno> on failure; <path> is
//! absolute (a relative one joined to the caller's working directory or
//! to its directory descriptor, read from /proc), `.` and `..` resolved
//! as text, links not followed; <detail> is the first arguments of an
//! exec, `r`, `w` or `rd` (O_DIRECTORY) for an open. No seccomp filter
//! and no preloaded library: every system call stops twice, and the
//! traced programs run unchanged, only slower. Its exit status is the
//! program's. PTRACE_GET_SYSCALL_INFO (linux 5.3) reads the call, so the
//! one tracer serves x86_64 and aarch64.
//!
//! report: each line's path with the longest --root directory replaced by
//! `{<name>}`, then the table's first rule for the phase and OS whose
//! kind and pattern match gives its class. Output, Markdown: the programs
//! (each executed path, how often), the file roots (each rule an open or
//! a failed exec matched, with how many distinct files, opens, one
//! example and the program that opened most of them), and every line no
//! rule matches (unclassified). A rule's
//! pattern is a glob (`*` matches any run of characters) where
//! `{posix}` matches one path component that the --kit table names as a
//! host program of the OS and phase.
//!
//! census-hosts.tsv: phase, os, kind, pattern, class, note; tab-separated;
//! `*` in phase, os or kind matches any. Phases: build-r (R's build and
//! the recommended packages'), run-r (an R session), build-pkg (a
//! package build).
//!
//! Under any other name, census is a shim (macOS and Windows, where
//! there is no tracer; w18 G1's plan): a directory of copies named after
//! the host's programs, first on PATH, each logging its run to a file of
//! its own in the directory CENSUS_LOG names, in trace's format, then
//! running the program of that name found on PATH after the shim
//! directory (CENSUS_SHIM_DIR) and exiting with its status. It sees what
//! is started by name through PATH, not by absolute path.
//!
//! --kit: the kit table (zigbuild/toolchain/kit.tsv; wave 19 G15), whose
//! host rows (source host) are the host programs r-zig allows, each with
//! its OSes and phases: /bin/sh, and in a package build the POSIX
//! utilities configure scripts ran in w18 G1's traces (until wave 19
//! census-posix.txt, which census generated from those traces).
//!
//! posix: checks the kit table's host programs against POSIX.1-2024's
//! utilities, so it allows no other program (w18 decision D1 a).
const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;
const Dir = Io.Dir;
const mem = std.mem;

const usage =
    \\usage: census trace -o <log> -- <program> [<arg>...]
    \\       census report --table <tsv> --phase <phase> --os <os>
    \\                     [--kit <kit.tsv>] [--root <name>=<dir>]... <log>...
    \\       census posix <kit.tsv>
    \\
;

pub fn main(init: std.process.Init) !u8 {
    const arena = init.arena.allocator();
    const io = init.io;
    const args = try init.minimal.args.toSlice(arena);
    const self = std.fs.path.stem(std.fs.path.basename(args[0]));
    if (!mem.eql(u8, self, "census")) return shim(arena, io, init.environ_map, self, args);
    if (args.len >= 2 and mem.eql(u8, args[1], "trace")) {
        if (args.len >= 6 and mem.eql(u8, args[2], "-o") and mem.eql(u8, args[4], "--")) {
            if (builtin.os.tag != .linux) {
                std.debug.print("census trace: linux only (macOS and Windows: a PATH logger)\n", .{});
                return 2;
            }
            return Tracer.run(arena, io, init.environ_map, init.minimal.environ, args[3], args[5..]);
        }
    } else if (args.len >= 2 and mem.eql(u8, args[1], "report")) {
        return reportMain(arena, io, args[2..]);
    } else if (args.len == 3 and mem.eql(u8, args[1], "posix")) {
        const text = try Dir.cwd().readFileAlloc(io, args[2], arena, .limited(1 << 20));
        const bad = try notPosix(arena, try kitHostNames(arena, text, null, null));
        for (bad) |n| std.debug.print("error: {s}: {s} is not a POSIX.1-2024 utility\n", .{ args[2], n });
        return if (bad.len == 0) 0 else 1;
    }
    std.debug.print("{s}", .{usage});
    return 2;
}

// ---------------------------------------------------------------------------
// shim

fn shim(a: mem.Allocator, io: Io, env: *std.process.Environ.Map, name: []const u8, args: []const []const u8) !u8 {
    const windows = builtin.os.tag == .windows;
    const shim_dir = env.get("CENSUS_SHIM_DIR") orelse "";
    const real = blk: {
        var it = mem.tokenizeScalar(u8, env.get("PATH") orelse "", if (windows) ';' else ':');
        while (it.next()) |d| {
            if (shim_dir.len > 0 and sameDir(d, shim_dir)) continue;
            for ([_][]const u8{ "", ".exe", ".com", ".bat", ".cmd" }) |ext| {
                if (!windows and ext.len > 0) break;
                const p = try std.fmt.allocPrint(a, "{s}{c}{s}{s}", .{ d, std.fs.path.sep, name, ext });
                const st = Dir.cwd().statFile(io, p, .{}) catch continue;
                if (st.kind == .file) break :blk p;
            }
        }
        std.debug.print("census shim: {s} not found on PATH after {s}\n", .{ name, shim_dir });
        return 127;
    };
    if (env.get("CENSUS_LOG")) |dir| {
        var id: [8]u8 = undefined;
        io.random(&id);
        const hex = std.fmt.bytesToHex(id, .lower);
        var line: std.ArrayList(u8) = .empty;
        try line.print(a, "{s}\texec\t0\t{s}\t", .{ hex, real });
        for (args, 0..) |x, i| {
            if (i > 0) try line.append(a, ' ');
            for (x) |c| try line.append(a, if (c == '\t' or c == '\n' or c == '\r') ' ' else c);
        }
        try line.append(a, '\n');
        const f = try std.fmt.allocPrint(a, "{s}{c}{s}.log", .{ dir, std.fs.path.sep, hex });
        Dir.cwd().writeFile(io, .{ .sub_path = f, .data = line.items }) catch |err|
            std.debug.print("census shim: cannot write {s}: {t}\n", .{ f, err });
    }
    const argv = try a.alloc([]const u8, args.len);
    argv[0] = real;
    @memcpy(argv[1..], args[1..]);
    var child = try std.process.spawn(io, .{ .argv = argv });
    return switch (try child.wait(io)) {
        .exited => |c| c,
        else => 128,
    };
}

fn sameDir(x: []const u8, y: []const u8) bool {
    const tx = mem.trimEnd(u8, x, "/\\");
    const ty = mem.trimEnd(u8, y, "/\\");
    if (builtin.os.tag == .windows) return std.ascii.eqlIgnoreCase(tx, ty);
    return mem.eql(u8, tx, ty);
}

// ---------------------------------------------------------------------------
// trace

const Tracer = if (builtin.os.tag == .linux) struct {
    const linux = std.os.linux;
    const PTRACE = linux.PTRACE;
    const WALL = 0x40000000;
    const sigtrap = 5;
    const sigstop = 19;

    const nr_execve: u64 = @backingInt(linux.SYS.execve);
    const nr_execveat: u64 = @backingInt(linux.SYS.execveat);
    const nr_openat: u64 = @backingInt(linux.SYS.openat);
    const nr_openat2: u64 = @backingInt(linux.SYS.openat2);
    const nr_open: ?u64 = if (@hasField(linux.SYS, "open")) @backingInt(@field(linux.SYS, "open")) else null;

    /// struct ptrace_syscall_info
    const Info = extern struct {
        op: u8,
        pad: [3]u8,
        arch: u32,
        ip: u64,
        sp: u64,
        /// entry: nr, args[6]; exit: rval (i64), is_error (u8)
        data: [8]u64,
    };

    const Pending = struct { kind: enum { exec, open }, path: []const u8, detail: []const u8 };

    const State = struct {
        arena: mem.Allocator,
        gpa: mem.Allocator,
        w: *Io.Writer,
        pending: std.AutoHashMapUnmanaged(i32, Pending) = .empty,
        known: std.AutoHashMapUnmanaged(i32, void) = .empty,
    };

    fn run(arena: mem.Allocator, io: Io, env: *std.process.Environ.Map, environ: std.process.Environ, out: []const u8, argv: []const []const u8) !u8 {
        const prog = try findProgram(arena, io, env.get("PATH") orelse "/usr/bin:/bin", argv[0]) orelse {
            std.debug.print("census trace: {s} not found on PATH\n", .{argv[0]});
            return 127;
        };
        const prog_z = try arena.dupeSentinel(u8, prog, 0);
        const argv_z = try arena.allocSentinel(?[*:0]const u8, argv.len, null);
        for (argv, 0..) |a, i| argv_z[i] = (try arena.dupeSentinel(u8, a, 0)).ptr;
        const envp: [*:null]const ?[*:0]const u8 = environ.block.slice.ptr;

        var file = try Dir.cwd().createFile(io, out, .{});
        defer file.close(io);
        var buf: [1 << 16]u8 = undefined;
        var fw = file.writer(io, &buf);

        const rc = linux.fork();
        if (linux.errno(rc) != .SUCCESS) return error.ForkFailed;
        const child: i32 = @intCast(rc);
        if (child == 0) {
            _ = linux.ptrace(PTRACE.TRACEME, 0, 0, 0, 0);
            _ = linux.kill(linux.getpid(), .STOP);
            _ = linux.execve(prog_z, argv_z, envp);
            linux.exit_group(127);
        }
        var s: State = .{ .arena = arena, .gpa = std.heap.page_allocator, .w = &fw.interface };
        var status: u32 = 0;
        if (linux.errno(linux.wait4(child, @ptrCast(&status), WALL, null)) != .SUCCESS) return error.WaitFailed;
        const opts = PTRACE.O.TRACESYSGOOD | PTRACE.O.TRACEFORK | PTRACE.O.TRACEVFORK |
            PTRACE.O.TRACECLONE | PTRACE.O.TRACEEXEC | PTRACE.O.EXITKILL;
        _ = linux.ptrace(PTRACE.SETOPTIONS, child, 0, opts, 0);
        try s.known.put(arena, child, {});
        _ = linux.ptrace(PTRACE.SYSCALL, child, 0, 0, 0);
        var exit_code: u8 = 0;
        while (true) {
            const r = linux.wait4(-1, @ptrCast(&status), WALL, null);
            if (linux.errno(r) == .CHILD) break;
            if (linux.errno(r) == .INTR) continue;
            if (linux.errno(r) != .SUCCESS) return error.WaitFailed;
            const pid: i32 = @intCast(r);
            if (status & 0xff != 0x7f) {
                // exited or killed: not stopped
                if (pid == child) exit_code = if (status & 0x7f == 0) @truncate(status >> 8) else 128 + @as(u8, @truncate(status & 0x7f));
                _ = s.known.remove(pid);
                _ = s.pending.remove(pid);
                continue;
            }
            const sig: u32 = (status >> 8) & 0xff;
            const event: u32 = status >> 16;
            var inject: usize = 0;
            if (sig == sigtrap | 0x80) {
                try syscallStop(&s, pid);
            } else if (sig == sigtrap and event != 0) {
                if (event == PTRACE.EVENT.FORK or event == PTRACE.EVENT.VFORK or event == PTRACE.EVENT.CLONE) {
                    var new: usize = 0;
                    _ = linux.ptrace(PTRACE.GETEVENTMSG, pid, 0, @intFromPtr(&new), 0);
                    try fw.interface.print("{d}\tfork\t{d}\t\t\n", .{ pid, new });
                } else if (event == PTRACE.EVENT.EXEC) {
                    // a thread that execs takes the leader's id
                    var old: usize = 0;
                    _ = linux.ptrace(PTRACE.GETEVENTMSG, pid, 0, @intFromPtr(&old), 0);
                    const o: i32 = @intCast(old);
                    if (o != pid) if (s.pending.fetchRemove(o)) |kv| try s.pending.put(s.gpa, pid, kv.value);
                }
            } else if (sig == sigstop and !s.known.contains(pid)) {
                try s.known.put(arena, pid, {}); // a new tracee's first stop
            } else if (sig != sigtrap) {
                inject = sig;
            }
            if (!s.known.contains(pid)) try s.known.put(arena, pid, {});
            _ = linux.ptrace(PTRACE.SYSCALL, pid, 0, inject, 0);
        }
        try fw.interface.flush();
        return exit_code;
    }

    fn syscallStop(s: *State, pid: i32) !void {
        var info: Info = std.mem.zeroes(Info);
        const n = linux.ptrace(PTRACE.GET_SYSCALL_INFO, pid, @sizeOf(Info), @intFromPtr(&info), 0);
        if (linux.errno(n) != .SUCCESS) return;
        switch (info.op) {
            1 => { // entry
                const nr = info.data[0];
                const a = info.data[1..7];
                var scratch: std.heap.ArenaAllocator = .init(s.gpa);
                defer scratch.deinit();
                const sa = scratch.allocator();
                const p: ?Pending = if (nr == nr_execve)
                    .{ .kind = .exec, .path = try absPath(sa, pid, -100, try readStr(sa, pid, a[0])), .detail = try readArgv(sa, pid, a[1]) }
                else if (nr == nr_execveat)
                    .{ .kind = .exec, .path = try absPath(sa, pid, @truncate(@as(i64, @bitCast(a[0]))), try readStr(sa, pid, a[1])), .detail = try readArgv(sa, pid, a[2]) }
                else if (nr == nr_openat)
                    .{ .kind = .open, .path = try absPath(sa, pid, @truncate(@as(i64, @bitCast(a[0]))), try readStr(sa, pid, a[1])), .detail = openMode(a[2]) }
                else if (nr == nr_openat2)
                    .{ .kind = .open, .path = try absPath(sa, pid, @truncate(@as(i64, @bitCast(a[0]))), try readStr(sa, pid, a[1])), .detail = openMode(readU64(pid, a[2]) orelse 0) }
                else if (nr_open != null and nr == nr_open.?)
                    .{ .kind = .open, .path = try absPath(sa, pid, -100, try readStr(sa, pid, a[0])), .detail = openMode(a[1]) }
                else
                    null;
                if (p) |v| try s.pending.put(s.gpa, pid, .{
                    .kind = v.kind,
                    .path = try s.gpa.dupe(u8, v.path),
                    .detail = try s.gpa.dupe(u8, v.detail),
                });
            },
            2 => { // exit
                const v = s.pending.fetchRemove(pid) orelse return;
                defer s.gpa.free(v.value.path);
                defer s.gpa.free(v.value.detail);
                const rval: i64 = @bitCast(info.data[0]);
                try s.w.print("{d}\t{t}\t{d}\t", .{ pid, v.value.kind, rval });
                try clean(s.w, v.value.path);
                try s.w.writeByte('\t');
                try clean(s.w, v.value.detail);
                try s.w.writeByte('\n');
            },
            else => {},
        }
    }

    fn clean(w: *Io.Writer, s: []const u8) !void {
        for (s) |c| try w.writeByte(if (c == '\t' or c == '\n' or c == '\r') ' ' else c);
    }

    fn openMode(flags: u64) []const u8 {
        if (flags & 0o200000 != 0) return "rd"; // O_DIRECTORY
        return if (flags & 0o3 != 0 or flags & 0o100 != 0) "w" else "r"; // O_WRONLY, O_RDWR, O_CREAT
    }

    fn readMem(pid: i32, addr: u64, dst: []u8) usize {
        const local = [_]std.posix.iovec{.{ .base = dst.ptr, .len = dst.len }};
        const remote = [_]std.posix.iovec_const{.{ .base = @ptrFromInt(addr), .len = dst.len }};
        const r = linux.process_vm_readv(pid, &local, &remote, 0);
        return if (linux.errno(r) == .SUCCESS) r else 0;
    }

    fn readU64(pid: i32, addr: u64) ?u64 {
        if (addr == 0) return null;
        var b: [8]u8 = undefined;
        if (readMem(pid, addr, &b) != 8) return null;
        return mem.readInt(u64, &b, .little);
    }

    /// A NUL-terminated string of the tracee, up to 4096 bytes; read
    /// page by page, as the next page may not be mapped.
    fn readStr(a: mem.Allocator, pid: i32, addr: u64) ![]const u8 {
        if (addr == 0) return "";
        var out: std.ArrayList(u8) = .empty;
        var at = addr;
        while (out.items.len < 4096) {
            var chunk: [256]u8 = undefined;
            const to_page = 4096 - (at % 4096);
            const want: usize = @intCast(@min(chunk.len, to_page));
            const got = readMem(pid, at, chunk[0..want]);
            if (got == 0) break;
            if (mem.indexOfScalar(u8, chunk[0..got], 0)) |z| {
                try out.appendSlice(a, chunk[0..z]);
                break;
            }
            try out.appendSlice(a, chunk[0..got]);
            at += got;
        }
        return out.items;
    }

    /// The first arguments of an exec, joined by spaces, up to 160 bytes.
    fn readArgv(a: mem.Allocator, pid: i32, addr: u64) ![]const u8 {
        var out: std.ArrayList(u8) = .empty;
        var i: u64 = 0;
        while (i < 8 and out.items.len < 160) : (i += 1) {
            const p = readU64(pid, addr + i * 8) orelse break;
            if (p == 0) break;
            if (i > 0) try out.append(a, ' ');
            try out.appendSlice(a, try readStr(a, pid, p));
        }
        if (out.items.len > 160) out.shrinkRetainingCapacity(160);
        return out.items;
    }

    /// `path` as an absolute path: relative ones joined to the directory
    /// `dirfd` names (AT_FDCWD: the working directory) in the tracee.
    fn absPath(a: mem.Allocator, pid: i32, dirfd: i32, path: []const u8) ![]const u8 {
        if (path.len > 0 and path[0] == '/') return normalize(a, path);
        var link_buf: [64]u8 = undefined;
        const link = if (dirfd == -100)
            try std.fmt.bufPrint(&link_buf, "/proc/{d}/cwd\x00", .{pid})
        else
            try std.fmt.bufPrint(&link_buf, "/proc/{d}/fd/{d}\x00", .{ pid, dirfd });
        var dir_buf: [4096]u8 = undefined;
        const r = linux.readlink(@ptrCast(link.ptr), &dir_buf, dir_buf.len);
        if (linux.errno(r) != .SUCCESS) return normalize(a, try std.fmt.allocPrint(a, "?/{s}", .{path}));
        return normalize(a, try std.fmt.allocPrint(a, "{s}/{s}", .{ dir_buf[0..r], path }));
    }

    fn findProgram(a: mem.Allocator, io: Io, path_var: []const u8, name: []const u8) !?[]const u8 {
        if (mem.indexOfScalar(u8, name, '/') != null) return name;
        var it = mem.tokenizeScalar(u8, path_var, ':');
        while (it.next()) |d| {
            const p = try std.fmt.allocPrint(a, "{s}/{s}", .{ d, name });
            const st = Dir.cwd().statFile(io, p, .{}) catch continue;
            if (st.kind == .file and st.permissions.toMode() & 0o111 != 0) return p;
        }
        return null;
    }
} else struct {
    fn run(_: mem.Allocator, _: Io, _: *std.process.Environ.Map, _: std.process.Environ, _: []const u8, _: []const []const u8) !u8 {
        return 2;
    }
};

/// `.` and `..` resolved as text, repeated `/` folded; absolute paths only
/// (anything else is returned as it is).
pub fn normalize(a: mem.Allocator, p: []const u8) ![]const u8 {
    if (p.len == 0 or p[0] != '/') return p;
    var parts: std.ArrayList([]const u8) = .empty;
    var it = mem.tokenizeScalar(u8, p, '/');
    while (it.next()) |c| {
        if (mem.eql(u8, c, ".")) continue;
        if (mem.eql(u8, c, "..")) {
            _ = parts.pop();
        } else try parts.append(a, c);
    }
    return std.fmt.allocPrint(a, "/{s}", .{try mem.join(a, "/", parts.items)});
}

// ---------------------------------------------------------------------------
// report

pub const Rule = struct {
    phase: []const u8,
    os: []const u8,
    kind: []const u8,
    pattern: []const u8,
    class: []const u8,
    note: []const u8,
    line: usize,
};

pub fn parseTable(a: mem.Allocator, text: []const u8) ![]const Rule {
    var out: std.ArrayList(Rule) = .empty;
    var lines = mem.splitScalar(u8, text, '\n');
    var n: usize = 0;
    while (lines.next()) |raw| {
        n += 1;
        const line = mem.trimEnd(u8, raw, "\r");
        if (line.len == 0 or line[0] == '#') continue;
        var f: [6][]const u8 = .{ "", "", "", "", "", "" };
        var it = mem.splitScalar(u8, line, '\t');
        var k: usize = 0;
        while (it.next()) |c| : (k += 1) {
            if (k < 6) f[k] = c;
        }
        if (k < 5) {
            std.debug.print("error: table line {d}: {d} columns, want 6 (phase, os, kind, pattern, class, note)\n", .{ n, k });
            return error.BadTableLine;
        }
        if (mem.eql(u8, f[0], "phase")) continue; // the header
        try out.append(a, .{ .phase = f[0], .os = f[1], .kind = f[2], .pattern = f[3], .class = f[4], .note = f[5], .line = n });
    }
    return out.items;
}

fn listHas(list: []const u8, v: []const u8) bool {
    if (mem.eql(u8, list, "*")) return true;
    var it = mem.splitScalar(u8, list, ',');
    while (it.next()) |x| if (mem.eql(u8, x, v)) return true;
    return false;
}

/// Glob: `*` any run of characters; `{posix}` one path component the
/// list names.
pub fn match(pat: []const u8, s: []const u8, posix: []const []const u8) bool {
    if (pat.len == 0) return s.len == 0;
    if (pat[0] == '*') {
        var i: usize = 0;
        while (i <= s.len) : (i += 1) if (match(pat[1..], s[i..], posix)) return true;
        return false;
    }
    const tok = "{posix}";
    if (mem.startsWith(u8, pat, tok)) {
        const end = mem.indexOfScalar(u8, s, '/') orelse s.len;
        for (posix) |name| {
            if (mem.eql(u8, s[0..end], name)) return match(pat[tok.len..], s[end..], posix);
        }
        return false;
    }
    if (s.len == 0 or pat[0] != s[0]) return false;
    return match(pat[1..], s[1..], posix);
}

pub const Root = struct { name: []const u8, dir: []const u8 };

/// `path` with the longest root directory it lies in replaced by `{name}`;
/// always a copy in `a` (the report frees each log's text after reading it).
pub fn rooted(a: mem.Allocator, roots: []const Root, path: []const u8) ![]const u8 {
    var best: ?Root = null;
    for (roots) |r| {
        if (!mem.startsWith(u8, path, r.dir)) continue;
        if (path.len > r.dir.len and path[r.dir.len] != '/') continue;
        if (best == null or r.dir.len > best.?.dir.len) best = r;
    }
    const r = best orelse return a.dupe(u8, path);
    return std.fmt.allocPrint(a, "{{{s}}}{s}", .{ r.name, path[r.dir.len..] });
}

pub fn classify(rules: []const Rule, phase: []const u8, os: []const u8, kind: []const u8, path: []const u8, posix: []const []const u8) ?usize {
    for (rules, 0..) |r, i| {
        if (!listHas(r.phase, phase) or !listHas(r.os, os) or !listHas(r.kind, kind)) continue;
        if (match(r.pattern, path, posix)) return i;
    }
    return null;
}

const Count = struct {
    ok: usize = 0,
    failed: usize = 0,
    rule: ?usize = null,
    example: []const u8 = "",
    files: usize = 0,
    /// the programs whose processes made these calls, how often each
    by: std.StringArrayHashMapUnmanaged(usize) = .empty,

    fn top(c: Count) []const u8 {
        var best: []const u8 = "?";
        var n: usize = 0;
        for (c.by.keys(), c.by.values()) |k, v| if (v > n) {
            best = k;
            n = v;
        };
        return best;
    }
};

fn reportMain(a: mem.Allocator, io: Io, args: []const []const u8) !u8 {
    var table: ?[]const u8 = null;
    var phase: ?[]const u8 = null;
    var os: ?[]const u8 = null;
    var kit_path: ?[]const u8 = null;
    var roots: std.ArrayList(Root) = .empty;
    var logs: std.ArrayList([]const u8) = .empty;
    var i: usize = 0;
    while (i < args.len) : (i += 1) {
        const x = args[i];
        const takes = mem.eql(u8, x, "--table") or mem.eql(u8, x, "--phase") or mem.eql(u8, x, "--os") or
            mem.eql(u8, x, "--kit") or mem.eql(u8, x, "--root");
        if (!takes) {
            try logs.append(a, x);
            continue;
        }
        if (i + 1 >= args.len) break;
        i += 1;
        const v = args[i];
        if (mem.eql(u8, x, "--table")) table = v else if (mem.eql(u8, x, "--phase")) phase = v else if (mem.eql(u8, x, "--os")) os = v else if (mem.eql(u8, x, "--kit")) kit_path = v else {
            const eq = mem.indexOfScalar(u8, v, '=') orelse break;
            try roots.append(a, .{ .name = v[0..eq], .dir = mem.trimEnd(u8, v[eq + 1 ..], "/") });
        }
    } else if (table != null and phase != null and os != null and logs.items.len > 0) {
        const rules = try parseTable(a, try Dir.cwd().readFileAlloc(io, table.?, a, .limited(1 << 20)));
        var posix: []const []const u8 = &.{};
        if (kit_path) |p| {
            const text = try Dir.cwd().readFileAlloc(io, p, a, .limited(1 << 20));
            const bad = try notPosix(a, try kitHostNames(a, text, null, null));
            for (bad) |n| std.debug.print("error: {s}: {s} is not a POSIX.1-2024 utility\n", .{ p, n });
            if (bad.len > 0) return 1;
            posix = try kitHostNames(a, text, os.?, phase.?);
        }
        var r: Report = .{ .a = a, .rules = rules, .phase = phase.?, .os = os.?, .posix = posix, .roots = roots.items };
        for (logs.items) |l| {
            const text = Dir.cwd().readFileAlloc(io, l, std.heap.page_allocator, .unlimited) catch |err| {
                std.debug.print("error: cannot read {s}: {t}\n", .{ l, err });
                return 1;
            };
            defer std.heap.page_allocator.free(text);
            try r.add(text);
        }
        var out: std.ArrayList(u8) = .empty;
        try r.write(&out);
        var stdout_buf: [4096]u8 = undefined;
        var fw = Io.File.stdout().writer(io, &stdout_buf);
        try fw.interface.writeAll(out.items);
        try fw.interface.flush();
        return 0;
    }
    std.debug.print("{s}", .{usage});
    return 2;
}

pub const Report = struct {
    a: mem.Allocator,
    rules: []const Rule,
    phase: []const u8,
    os: []const u8,
    posix: []const []const u8,
    roots: []const Root,
    lines: usize = 0,
    programs: std.StringArrayHashMapUnmanaged(Count) = .empty,
    /// per rule: opens, and their distinct files
    opens: std.AutoArrayHashMapUnmanaged(usize, Count) = .empty,
    files: std.StringHashMapUnmanaged(void) = .empty,
    unclassified: std.StringArrayHashMapUnmanaged(Count) = .empty,
    /// each process's program: its last exec, else its parent's
    prog: std.StringHashMapUnmanaged([]const u8) = .empty,

    pub fn add(r: *Report, text: []const u8) !void {
        var it = mem.splitScalar(u8, text, '\n');
        while (it.next()) |line| {
            if (line.len == 0) continue;
            var f = mem.splitScalar(u8, line, '\t');
            const pid = f.next() orelse continue;
            const kind = f.next() orelse continue;
            const result = f.next() orelse continue;
            if (mem.eql(u8, kind, "fork")) {
                if (r.prog.get(pid)) |p| try r.prog.put(r.a, try r.a.dupe(u8, result), p);
                continue;
            }
            const raw = f.next() orelse continue;
            const ok = result.len > 0 and result[0] != '-';
            r.lines += 1;
            const path = try rooted(r.a, r.roots, raw);
            if (mem.eql(u8, kind, "exec") and ok) try r.prog.put(r.a, try r.a.dupe(u8, pid), path);
            const by = r.prog.get(pid) orelse "?";
            const rule = classify(r.rules, r.phase, r.os, kind, path, r.posix);
            if (rule == null) {
                const key = try std.fmt.allocPrint(r.a, "{s} {s}", .{ kind, path });
                const g = try r.unclassified.getOrPut(r.a, key);
                if (!g.found_existing) g.value_ptr.* = .{};
                if (ok) g.value_ptr.ok += 1 else g.value_ptr.failed += 1;
                try bump(r.a, &g.value_ptr.by, by);
                continue;
            }
            if (mem.eql(u8, kind, "exec")) {
                // failed execs are PATH lookups: counted under their rule only
                if (ok) {
                    const g = try r.programs.getOrPut(r.a, path);
                    if (!g.found_existing) g.value_ptr.* = .{ .rule = rule };
                    g.value_ptr.ok += 1;
                    continue;
                }
            }
            const g = try r.opens.getOrPut(r.a, rule.?);
            if (!g.found_existing) g.value_ptr.* = .{ .rule = rule, .example = path };
            if (ok) g.value_ptr.ok += 1 else g.value_ptr.failed += 1;
            try bump(r.a, &g.value_ptr.by, by);
            const fk = try std.fmt.allocPrint(r.a, "{d} {s}", .{ rule.?, path });
            const fg = try r.files.getOrPut(r.a, fk);
            if (!fg.found_existing) g.value_ptr.files += 1;
        }
    }

    fn bump(a: mem.Allocator, m: *std.StringArrayHashMapUnmanaged(usize), k: []const u8) !void {
        const g = try m.getOrPut(a, k);
        g.value_ptr.* = if (g.found_existing) g.value_ptr.* + 1 else 1;
    }

    pub fn write(r: *Report, o: *std.ArrayList(u8)) !void {
        const a = r.a;
        try o.print(a, "# census: phase {s}, os {s}\n\n{d} lines; {d} programs; {d} unclassified\n\n", .{ r.phase, r.os, r.lines, r.programs.count(), r.unclassified.count() });
        const C = struct {
            keys: []const []const u8,
            vals: []const Count,
            pub fn lessThan(c: @This(), x: usize, y: usize) bool {
                if (c.vals[x].ok != c.vals[y].ok) return c.vals[x].ok > c.vals[y].ok;
                return mem.lessThan(u8, c.keys[x], c.keys[y]);
            }
        };
        r.programs.sort(C{ .keys = r.programs.keys(), .vals = r.programs.values() });
        try o.appendSlice(a, "## programs\n\n| program | class | runs | rule | note |\n|---|---|---|---|---|\n");
        for (r.programs.keys(), r.programs.values()) |k, v| {
            const rule = r.rules[v.rule.?];
            try o.print(a, "| `{s}` | {s} | {d} | {d} | {s} |\n", .{ k, rule.class, v.ok, rule.line, rule.note });
        }
        const R = struct {
            vals: []const Count,
            pub fn lessThan(c: @This(), x: usize, y: usize) bool {
                return c.vals[x].rule.? < c.vals[y].rule.?;
            }
        };
        r.opens.sort(R{ .vals = r.opens.values() });
        try o.appendSlice(a, "\n## file roots (opens; failed execs are PATH lookups)\n\n| rule | kind | pattern | class | files | ok | failed | example | mostly by | note |\n|---|---|---|---|---|---|---|---|---|---|\n");
        for (r.opens.values()) |v| {
            const rule = r.rules[v.rule.?];
            try o.print(a, "| {d} | {s} | `{s}` | {s} | {d} | {d} | {d} | `{s}` | `{s}` | {s} |\n", .{ rule.line, rule.kind, rule.pattern, rule.class, v.files, v.ok, v.failed, v.example, v.top(), rule.note });
        }
        try o.appendSlice(a, "\n## unclassified\n\n");
        if (r.unclassified.count() == 0) try o.appendSlice(a, "none\n");
        for (r.unclassified.keys(), r.unclassified.values()) |k, v|
            try o.print(a, "- `{s}` ok {d} failed {d} (by `{s}`)\n", .{ k, v.ok, v.failed, v.top() });
    }
};

// ---------------------------------------------------------------------------
// POSIX.1-2024 (IEEE Std 1003.1-2024), Shell and Utilities, section 4's
// utilities, with `[` for test

const posix_utilities = [_][]const u8{
    "[",         "admin",  "alias",    "ar",       "asa",      "at",      "awk",        "basename", "batch", "bc",
    "bg",        "c17",    "c99",      "cal",      "cat",      "cd",      "cflow",      "chgrp",    "chmod", "chown",
    "cksum",     "cmp",    "comm",     "command",  "compress", "cp",      "crontab",    "csplit",   "ctags", "cut",
    "cxref",     "date",   "dd",       "delta",    "df",       "diff",    "dirname",    "du",       "echo",  "ed",
    "env",       "ex",     "expand",   "expr",     "false",    "fc",      "fg",         "file",     "find",  "fold",
    "fuser",     "gencat", "get",      "getconf",  "getopts",  "gettext", "grep",       "hash",     "head",  "iconv",
    "id",        "ipcrm",  "ipcs",     "jobs",     "join",     "kill",    "lex",        "link",     "ln",    "locale",
    "localedef", "logger", "logname",  "lp",       "ls",       "m4",      "mailx",      "make",     "man",   "mesg",
    "mkdir",     "mkfifo", "more",     "msgfmt",   "mv",       "newgrp",  "ngettext",   "nice",     "nl",    "nm",
    "nohup",     "od",     "paste",    "patch",    "pathchk",  "pax",     "pr",         "printf",   "prs",   "ps",
    "pwd",       "read",   "readlink", "realpath", "renice",   "rm",      "rmdel",      "rmdir",    "sact",  "sccs",
    "sed",       "sh",     "sleep",    "sort",     "split",    "strings", "strip",      "stty",     "tabs",  "tail",
    "talk",      "tee",    "test",     "time",     "timeout",  "touch",   "tput",       "tr",       "true",  "tsort",
    "tty",       "type",   "ulimit",   "umask",    "unalias",  "uname",   "uncompress", "unexpand", "unget", "uniq",
    "unlink",    "uucp",   "uudecode", "uuencode", "uustat",   "uux",     "val",        "vi",       "wait",  "wc",
    "what",      "who",    "write",    "xargs",    "xgettext", "yacc",    "zcat",
};

fn isPosix(name: []const u8) bool {
    for (posix_utilities) |u| if (mem.eql(u8, u, name)) return true;
    return false;
}

/// Whether a kit table field (`*`, `-` or a comma list) holds `x`.
fn fieldHas(field: []const u8, x: []const u8) bool {
    if (mem.eql(u8, field, "*")) return true;
    var it = mem.splitScalar(u8, field, ',');
    while (it.next()) |y| if (mem.eql(u8, y, x)) return true;
    return false;
}

/// The names of the kit table's host rows (zigbuild/toolchain/kit.tsv:
/// tool, source, os, scope, group, dir, names, note; tab-separated,
/// `#` comments, a header line) on `os` in `phase`, or on any when null.
pub fn kitHostNames(a: mem.Allocator, text: []const u8, os: ?[]const u8, phase: ?[]const u8) ![]const []const u8 {
    var out: std.ArrayList([]const u8) = .empty;
    var header = true;
    var it = mem.splitScalar(u8, text, '\n');
    while (it.next()) |raw| {
        const line = mem.trimEnd(u8, raw, "\r");
        if (line.len == 0 or line[0] == '#') continue;
        if (header) {
            header = false;
            continue;
        }
        var f: [8][]const u8 = undefined;
        var k: usize = 0;
        var cols = mem.splitScalar(u8, line, '\t');
        while (cols.next()) |c| : (k += 1) {
            if (k == f.len) return error.KitLine;
            f[k] = c;
        }
        if (k != f.len) return error.KitLine;
        if (!mem.eql(u8, f[1], "host")) continue;
        if (os) |o| if (!fieldHas(f[2], o)) continue;
        if (phase) |p| if (!fieldHas(f[3], p)) continue;
        var ns = mem.splitScalar(u8, f[6], ',');
        while (ns.next()) |n| try out.append(a, n);
    }
    return out.items;
}

/// The names that are not POSIX utilities.
pub fn notPosix(a: mem.Allocator, list: []const []const u8) ![]const []const u8 {
    var bad: std.ArrayList([]const u8) = .empty;
    for (list) |n| if (!isPosix(n)) try bad.append(a, n);
    return bad.items;
}

// ---------------------------------------------------------------------------
// `zig test zigbuild/tools/census.zig` (rzig's test.sh runs it)

const testing = std.testing;

test "normalize, rooted: . and .., the longest root" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try testing.expectEqualStrings("/usr/lib/x.so", try normalize(a, "/usr/./bin/../lib//x.so"));
    try testing.expectEqualStrings("/", try normalize(a, "/.."));
    const roots = [_]Root{ .{ .name = "src", .dir = "/w/src" }, .{ .name = "env", .dir = "/w/src/.pixi/envs/default" } };
    try testing.expectEqualStrings("{env}/bin/zig", try rooted(a, &roots, "/w/src/.pixi/envs/default/bin/zig"));
    try testing.expectEqualStrings("{src}/build.zig", try rooted(a, &roots, "/w/src/build.zig"));
    try testing.expectEqualStrings("/w/src2/x", try rooted(a, &roots, "/w/src2/x"));
}

test "match and classify: globs, {posix}, the first rule of the phase and OS" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const posix = [_][]const u8{ "sed", "uname" };
    try testing.expect(match("/usr/bin/{posix}", "/usr/bin/sed", &posix));
    try testing.expect(!match("/usr/bin/{posix}", "/usr/bin/gawk", &posix));
    try testing.expect(!match("/usr/bin/{posix}", "/usr/bin/sed/x", &posix));
    try testing.expect(match("{src}/*", "{src}/a/b", &posix));
    const rules = try parseTable(a, "phase\tos\tkind\tpattern\tclass\tnote\n" ++
        "# comment\n" ++
        "*\tlinux\texec\t/bin/sh\tsh\tD1 a\n" ++
        "build-pkg\tlinux\texec\t/usr/bin/{posix}\tposix\tD1 a\n" ++
        "*\tlinux\texec\t/usr/bin/*\tfinding\thost program\n" ++
        "run-r,build-r\t*\topen\t/etc/*\thost-data\n");
    try testing.expectEqual(4, rules.len);
    try testing.expectEqual(0, classify(rules, "build-r", "linux", "exec", "/bin/sh", &posix).?);
    try testing.expectEqual(1, classify(rules, "build-pkg", "linux", "exec", "/usr/bin/uname", &posix).?);
    try testing.expectEqual(2, classify(rules, "run-r", "linux", "exec", "/usr/bin/uname", &posix).?);
    try testing.expectEqual(3, classify(rules, "run-r", "macos", "open", "/etc/hosts", &posix).?);
    try testing.expectEqual(null, classify(rules, "build-pkg", "linux", "open", "/etc/hosts", &posix));
}

test "report: programs by path, opens by rule with distinct files, unclassified listed" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const rules = try parseTable(a, "*\t*\texec\t/bin/sh\tsh\n" ++
        "*\t*\texec\t{src}/*\town\n" ++
        "*\t*\topen\t{src}/*\town\n");
    var r: Report = .{ .a = a, .rules = rules, .phase = "build-r", .os = "linux", .posix = &.{}, .roots = &.{.{ .name = "src", .dir = "/w" }} };
    try r.add("1\texec\t0\t/bin/sh\tsh -c x\n" ++
        "2\texec\t0\t/bin/sh\tsh\n" ++
        "2\texec\t-2\t/w/bin/zig\tzig\n" ++
        "2\tfork\t3\t\t\n" ++
        "3\topen\t3\t/w/a.c\tr\n" ++
        "3\topen\t-2\t/w/a.c\tr\n" ++
        "3\topen\t4\t/w/b.c\tr\n" ++
        "3\topen\t4\t/etc/passwd\tr\n" ++
        "\n");
    try testing.expectEqual(7, r.lines);
    try testing.expectEqual(2, r.programs.get("/bin/sh").?.ok);
    // the failed exec under its rule (1), the opens under theirs (2)
    try testing.expectEqual(2, r.opens.count());
    try testing.expectEqual(2, r.opens.get(2).?.files);
    try testing.expectEqual(2, r.opens.get(2).?.ok);
    try testing.expectEqual(1, r.unclassified.count());
    var out: std.ArrayList(u8) = .empty;
    try r.write(&out);
    try testing.expect(mem.indexOf(u8, out.items, "- `open /etc/passwd` ok 1 failed 0 (by `/bin/sh`)") != null);
}

test "posix: the kit table's host names by OS and phase, POSIX utilities or not" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const kit = "# comment\ntool\tsource\tos\tscope\tgroup\tdir\tnames\tnote\n" ++
        "make\tbuilt\t*\tbuild-pkg\tbuild-tools\tusr/bin\tmake\tx\n" ++
        "sh\thost\tlinux,macos\tbuild-r,run-r,build-pkg\thost\t/bin\tsh\tx\n" ++
        "posix\thost\tlinux,macos\tbuild-pkg\thost\t/usr/bin\tsed,awk,gawk\tx\n";
    try testing.expectEqual(4, (try kitHostNames(a, kit, null, null)).len);
    try testing.expectEqual(4, (try kitHostNames(a, kit, "linux", "build-pkg")).len);
    try testing.expectEqual(1, (try kitHostNames(a, kit, "macos", "run-r")).len);
    try testing.expectEqual(0, (try kitHostNames(a, kit, "windows", null)).len);
    const bad = try notPosix(a, try kitHostNames(a, kit, null, null));
    try testing.expectEqual(1, bad.len);
    try testing.expectEqualStrings("gawk", bad[0]);
}

test "posix: the kit table allows /bin/sh and POSIX utilities only (D1 a)" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    // run from zigbuild/tools (rzig's test.sh)
    const text = try Dir.cwd().readFileAlloc(testing.io, "../toolchain/kit.tsv", a, .limited(1 << 20));
    const all = try kitHostNames(a, text, null, null);
    try testing.expectEqual(0, (try notPosix(a, all)).len);
    for ([_][]const u8{ "build-r", "run-r", "build-pkg" }) |p| {
        const sh = try kitHostNames(a, text, "linux", p);
        for (sh) |n| {
            if (mem.eql(u8, n, "sh")) break;
        } else return error.KitHasNoHostSh;
    }
    try testing.expectEqual(0, (try kitHostNames(a, text, "windows", null)).len);
}
