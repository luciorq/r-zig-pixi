//! getconf: system configuration values (the glibc tool, which make and
//! libtool call: `getconf ARG_MAX`, `getconf _NPROCESSORS_ONLN`,
//! `getconf PAGESIZE`, `getconf PATH_MAX /`).
//!
//! Usage: `getconf NAME` (a system variable), `getconf NAME PATH` (a
//! variable of a file: LINK_MAX, MAX_CANON, MAX_INPUT, NAME_MAX, PATH_MAX,
//! PIPE_BUF, FILESIZEBITS, _POSIX_CHOWN_RESTRICTED, _POSIX_NO_TRUNC,
//! _POSIX_VDISABLE, POSIX2_SYMLINKS, POSIX_ALLOC_SIZE_MIN and POSIX_REC_*), `getconf -a
//! [PATH]` (every name and value, as `%-35s %s`, PATH defaults to /), `-v
//! SPEC` (accepted; the names that depend on a specification, the
//! `POSIX_V7_LP64_OFF64_CFLAGS` kind, are listed without it), `--help`,
//! `--version`, `--`. A name that is no variable is "getconf: Unrecognized
//! variable `X'" with status 2, a variable that needs a path without one
//! (or one that does not take one with it, or more operands than that) the
//! usage text and status 2, a path that does not exist where the value
//! depends on the file system "getconf: pathconf: PATH: No such file or
//! directory" and status 3. A value that is not defined prints
//! `undefined`; in `-a` it is left empty.
//!
//! The names and the machine independent values are glibc's own (the
//! table in getconf_names.zig, from `getconf -a` of glibc 2.43 on Linux):
//! the POSIX and ISO C limits and versions, the _POSIX_* and _XOPEN_*
//! constants, the LFS, XBS5 and POSIX_V6/V7 programming environments (the
//! LP64 one, on every OS), PATH and CS_PATH (/bin:/usr/bin). Taken from
//! the system:
//!   _NPROCESSORS_ONLN, NPROCESSORS_ONLN: the CPUs that are online
//!     (Linux: /sys/devices/system/cpu/online; elsewhere the logical
//!     processors std counts); _NPROCESSORS_CONF, NPROCESSORS_CONF: the
//!     CPUs the system has (Linux: the cpuN entries of /sys/devices/system/
//!     cpu, else the online count).
//!   PAGESIZE, PAGE_SIZE: the page size of this process.
//!   ARG_MAX: Linux, as the kernel limits it: a quarter of the stack limit,
//!     at least 131072 and at most 6291456 (3/4 of 8 MiB, which is what an
//!     unlimited stack gives); macOS: sysctl kern.argmax (1048576 if it
//!     cannot be read); Windows: 32767 (the limit of a command line).
//!   OPEN_MAX: the soft limit on open files (undefined when unlimited);
//!     Windows: 8192 (the C runtime's limit on handles). CHILD_MAX: the
//!     soft limit on processes (undefined when unlimited and on Windows).
//!   CLK_TCK: 100 (the kernel's USER_HZ; Windows has no tick: 100 too).
//!   GNU_LIBC_VERSION, GNU_LIBPTHREAD_VERSION: only when this program is
//!     linked to glibc (`glibc 2.43`, `NPTL 2.43`); else unrecognized, as
//!     they are on macOS and in the reference's other systems.
//! By OS (Linux / macOS / Windows):
//!   NGROUPS_MAX 65536 / 16 / undefined; HOST_NAME_MAX 64 / 255 / 255;
//!   LOGIN_NAME_MAX and LOGNAME_MAX 256 / 255 / 256; PATH_MAX 4096 / 1024
//!   / 260; PIPE_BUF 4096 / 512 / 4096; NAME_MAX 255 on all; LINK_MAX:
//!   Linux 65535 on btrfs and 127 on any other file system (glibc's
//!   fallback; the file's file system is asked with fstatfs), macOS 32767,
//!   Windows 1023 (the NTFS limit); MAX_CANON and MAX_INPUT 255 / what pathconf says (1024 for a terminal, else undefined) /
//!   undefined; _POSIX_CHOWN_RESTRICTED 1 / 200112 / undefined;
//!   _POSIX_NO_TRUNC 1 / 200112 / 1; _POSIX_VDISABLE 0 / what pathconf says (255 for a terminal, else undefined) / undefined;
//!   FILESIZEBITS (Linux only) 255 on btrfs, 32 elsewhere; POSIX_ALLOC_SIZE_MIN,
//!   POSIX_REC_MIN_XFER_SIZE, POSIX_REC_XFER_ALIGN (Linux only) the page size;
//!   POSIX2_SYMLINKS 1 / 1 / undefined.
//!   The macOS values are checked in a Zig test against what the system
//!   itself answers (sysconf and pathconf); the Windows ones are the
//!   documented limits of the platform (no call answers them) and a Zig
//!   test pins them. Constants of the OS, not asked of the machine: on
//!   macOS NGROUPS_MAX, HOST_NAME_MAX, LOGIN_NAME_MAX, CLK_TCK, PATH_MAX,
//!   PIPE_BUF, LINK_MAX, _POSIX_VDISABLE, _POSIX_CHOWN_RESTRICTED;
//!   on Windows all of those and ARG_MAX, OPEN_MAX; asked of the machine on
//!   every OS: the processor counts, PAGESIZE, and (macOS, Linux) ARG_MAX, OPEN_MAX, CHILD_MAX.
//! Not in the table (unrecognized): the sizes of the CPU caches
//! (LEVEL1_ICACHE_SIZE ...), _PHYS_PAGES, _AVPHYS_PAGES, PTHREAD_STACK_MIN,
//! SIGQUEUE_MAX: they cannot be known without a C library. SC_KERNEL_BITS,
//! SC_CPU_VERSION and KERNEL_BITMODE (config.guess asks for them on other
//! systems) are unrecognized, as on Linux.
const std = @import("std");
const builtin = @import("builtin");
const applet = @import("applet.zig");
const opts = @import("opts.zig");
const names = @import("getconf_names.zig");

const Dyn = names.Dyn;
const Entry = names.Entry;

const os = builtin.os.tag;
const is_linux = os == .linux;
const is_mac = os.isDarwin();
const is_win = os == .windows;

const usage_text = "Usage: getconf [-v specification] variable_name [pathname]\n       getconf -a [pathname]\n";
const help_text = "Usage: getconf [-v SPEC] VAR\n  or:  getconf [-v SPEC] PATH_VAR PATH\n\nGet the configuration value for variable VAR, or for variable PATH_VAR\nfor path PATH.  If SPEC is given, give values for compilation\nenvironment SPEC.\n";

/// A value: its text, "not defined", or why a path was refused.
const Res = union(enum) { text: []const u8, undef, bad_path: anyerror };

fn num(ctx: *applet.Ctx, n: u64) !Res {
    return .{ .text = try std.fmt.allocPrint(ctx.arena, "{d}", .{n}) };
}

fn find(name: []const u8) ?*const Entry {
    for (&names.table) |*e| {
        if (std.mem.eql(u8, e.name, name)) return e;
    }
    return null;
}

// ------------------------------------------------------------ the system

fn countList(text: []const u8) ?u64 {
    var total: u64 = 0;
    var it = std.mem.tokenizeAny(u8, text, ",\n");
    while (it.next()) |part| {
        if (std.mem.indexOfScalar(u8, part, '-')) |dash| {
            const a = std.fmt.parseInt(u64, part[0..dash], 10) catch return null;
            const b = std.fmt.parseInt(u64, part[dash + 1 ..], 10) catch return null;
            if (b < a) return null;
            total += b - a + 1;
        } else {
            _ = std.fmt.parseInt(u64, part, 10) catch return null;
            total += 1;
        }
    }
    return if (total > 0) total else null;
}

/// The processors that are online.
fn cpusOnline(ctx: *applet.Ctx) u64 {
    if (is_linux) {
        if (ctx.cwd.readFileAlloc(ctx.io, "/sys/devices/system/cpu/online", ctx.arena, .limited(1 << 16))) |text| {
            if (countList(text)) |n| return n;
        } else |_| {}
    }
    return std.Thread.getCpuCount() catch 1;
}

/// The processors the system has: the `cpuN` entries on Linux.
fn cpusConfigured(ctx: *applet.Ctx) u64 {
    if (is_linux) {
        if (ctx.cwd.openDir(ctx.io, "/sys/devices/system/cpu", .{ .iterate = true })) |dd| {
            var d = dd;
            defer d.close(ctx.io);
            var n: u64 = 0;
            var it = d.iterate();
            while (it.next(ctx.io) catch null) |e| {
                const nm = e.name;
                if (nm.len > 3 and std.mem.startsWith(u8, nm, "cpu")) {
                    var digits = true;
                    for (nm[3..]) |c| {
                        if (c < '0' or c > '9') digits = false;
                    }
                    if (digits) n += 1;
                }
            }
            if (n > 0) return n;
        } else |_| {}
    }
    return cpusOnline(ctx);
}

/// A soft resource limit; null when it is unlimited or cannot be read.
fn rlimitCur(res: std.posix.rlimit_resource) ?u64 {
    if (comptime is_win) return null;
    const l = std.posix.getrlimit(res) catch return null;
    if (l.cur == std.posix.RLIM.INFINITY) return null;
    return @intCast(l.cur);
}

fn sysctlInt(name: [*:0]const u8) ?u64 {
    if (comptime !is_mac) return null;
    var v: c_int = 0;
    var len: usize = @sizeOf(c_int);
    if (std.c.sysctlbyname(name, &v, &len, null, 0) != 0) return null;
    return if (v > 0) @intCast(v) else null;
}

extern "c" fn pathconf(path: [*:0]const u8, name: c_int) c_long;

/// pathconf of the system (macOS), null when it says "no limit" or refuses the path.
fn macPathconf(ctx: *applet.Ctx, path: ?[]const u8, name: c_int) ?u64 {
    if (comptime !is_mac) return null;
    const z = std.mem.concatWithSentinel(ctx.arena, u8, &.{path orelse "/"}, 0) catch return null;
    const n = pathconf(z.ptr, name);
    return if (n < 0) null else @intCast(n);
}

fn argMax() u64 {
    if (comptime is_win) return 32767;
    if (comptime is_mac) return sysctlInt("kern.argmax") orelse 1048576;
    const stack: ?u64 = rlimitCur(.STACK);
    if (stack) |s| return @min(@max(s / 4, 131072), 6291456);
    return 6291456;
}

const libc_is_glibc = builtin.link_libc and builtin.os.tag == .linux and builtin.abi.isGnu();

const glibc = struct {
    extern "c" fn gnu_get_libc_version() [*:0]const u8;
};

fn libcVersion() ?[]const u8 {
    if (comptime !libc_is_glibc) return null;
    return std.mem.span(glibc.gnu_get_libc_version());
}

/// The file system type of `path` (Linux), for the values that depend on it.
fn fsType(ctx: *applet.Ctx, path: []const u8) ?usize {
    if (comptime !is_linux) return null;
    var buf: [256]u8 align(8) = undefined;
    if (ctx.cwd.openDir(ctx.io, path, .{})) |dd| {
        var d = dd;
        defer d.close(ctx.io);
        return statfsType(d.handle, &buf);
    } else |_| {}
    const f = ctx.cwd.openFile(ctx.io, path, .{}) catch return null;
    defer f.close(ctx.io);
    return statfsType(f.handle, &buf);
}

fn statfsType(fd: i32, buf: *[256]u8) ?usize {
    const rc = std.os.linux.syscall2(.fstatfs, @as(usize, @bitCast(@as(isize, fd))), @intFromPtr(buf));
    if (std.os.linux.errno(rc) != .SUCCESS) return null;
    return std.mem.readInt(usize, buf[0..@sizeOf(usize)], builtin.cpu.arch.endian());
}

const btrfs_magic: usize = 0x9123683E;

// ----------------------------------------------------------- the values

/// Whether the value of `d` is read from the file (the path must exist).
fn needsFile(d: Dyn) bool {
    return switch (d) {
        .name_max, .link_max, .chown_restricted, .filesize_bits, .alloc_size_min, .rec_min_xfer, .rec_xfer_align, .symlinks2 => true,
        else => false,
    };
}

fn dynValue(ctx: *applet.Ctx, d: Dyn, path: ?[]const u8) !Res {
    if (path) |p| {
        if (needsFile(d)) {
            _ = ctx.cwd.statFile(ctx.io, p, .{}) catch |e| return .{ .bad_path = e };
        }
    }
    switch (d) {
        .arg_max => return num(ctx, argMax()),
        .child_max => {
            if (comptime is_win) return .undef;
            return if (rlimitCur(.NPROC)) |n| num(ctx, n) else .undef;
        },
        .clk_tck => return num(ctx, 100),
        .open_max => {
            if (comptime is_win) return num(ctx, 8192);
            return if (rlimitCur(.NOFILE)) |n| num(ctx, n) else .undef;
        },
        .page_size => return num(ctx, std.heap.pageSize()),
        .ngroups_max => return if (is_linux) num(ctx, 65536) else if (is_win) .undef else num(ctx, 16),
        .host_name_max => return num(ctx, if (is_linux) 64 else 255),
        .login_name_max => return num(ctx, if (is_mac) 255 else 256),
        .nproc_conf => return num(ctx, cpusConfigured(ctx)),
        .nproc_onln => return num(ctx, cpusOnline(ctx)),
        .libc_version => {
            const v = libcVersion() orelse return .undef;
            return .{ .text = try std.fmt.allocPrint(ctx.arena, "glibc {s}", .{v}) };
        },
        .pthread_version => {
            const v = libcVersion() orelse return .undef;
            return .{ .text = try std.fmt.allocPrint(ctx.arena, "NPTL {s}", .{v}) };
        },
        .path_max => return num(ctx, if (is_linux) 4096 else if (is_mac) 1024 else if (is_win) 260 else 1024),
        .name_max => return num(ctx, 255),
        .pipe_buf => return num(ctx, if (is_mac) 512 else 4096),
        .max_canon, .max_input => {
            if (comptime is_win) return .undef;
            // macOS answers only for a terminal: "undefined" for a file or a directory
            if (comptime is_mac) return if (macPathconf(ctx, path, if (d == .max_canon) 2 else 3)) |n| num(ctx, n) else .undef;
            return num(ctx, 255);
        },
        .no_trunc => return num(ctx, if (is_mac) 200112 else 1),
        .vdisable => {
            if (comptime is_win) return .undef;
            if (comptime is_mac) return if (macPathconf(ctx, path, 9)) |n| num(ctx, n) else .undef;
            return num(ctx, 0);
        },
        .chown_restricted => return if (is_win) .undef else num(ctx, if (is_mac) 200112 else 1),
        .link_max => {
            if (comptime is_linux) {
                const t = if (path) |p| fsType(ctx, p) else null;
                return num(ctx, if (t != null and t.? == btrfs_magic) 65535 else 127);
            }
            return num(ctx, if (is_win) 1023 else 32767);
        },
        .filesize_bits => {
            if (comptime !is_linux) return .undef;
            const t = if (path) |p| fsType(ctx, p) else null;
            return num(ctx, if (t != null and t.? == btrfs_magic) 255 else 32);
        },
        .alloc_size_min, .rec_min_xfer, .rec_xfer_align => return if (is_linux) num(ctx, std.heap.pageSize()) else .undef,
        .symlinks2 => return if (is_win) .undef else num(ctx, 1),
        .path_undef => return .undef,
    }
}

fn value(ctx: *applet.Ctx, e: *const Entry, path: ?[]const u8) !Res {
    switch (e.val) {
        .n => |n| return .{ .text = try std.fmt.allocPrint(ctx.arena, "{d}", .{n}) },
        .u => |n| return num(ctx, n),
        .s => |s| return .{ .text = s },
        .none => return .undef,
        .dyn => |d| return dynValue(ctx, d, path),
    }
}

/// Whether the name takes a path operand.
fn isPathVar(e: *const Entry) bool {
    return switch (e.val) {
        .dyn => |d| d.isPath(),
        else => false,
    };
}

/// Whether the variable exists on this system (the glibc ones need glibc).
fn available(e: *const Entry) bool {
    return switch (e.val) {
        .dyn => |d| switch (d) {
            .libc_version, .pthread_version => libcVersion() != null,
            else => true,
        },
        else => true,
    };
}

pub fn run(ctx: *applet.Ctx, args: []const []const u8) anyerror!u8 {
    var p: opts.Parser = .{
        .args = args,
        .shorts = "av:",
        .longs = &.{
            .{ .name = "help" },
            .{ .name = "version" },
        },
    };
    var all = false;
    while (p.next(ctx.arena) catch |e| return p.report(ctx, e)) |o| {
        if (std.mem.eql(u8, o.long, "help")) {
            try ctx.out.writeAll(help_text);
            return 0;
        } else if (std.mem.eql(u8, o.long, "version")) {
            try ctx.out.writeAll("getconf (rzig applets)\n");
            return 0;
        } else if (o.short == 'a') all = true;
        // -v SPEC: accepted, nothing in the table depends on it
    }
    const ops = p.rest();
    if (all) {
        if (ops.len > 1) return usage(ctx);
        const path = if (ops.len == 1) ops[0] else "/";
        for (&names.table) |*e| {
            if (!available(e)) continue;
            const r = try value(ctx, e, path);
            const text: []const u8 = switch (r) {
                .text => |t| t,
                else => "",
            };
            try ctx.out.print("{s:<35} {s}\n", .{ e.name, text });
        }
        return 0;
    }
    if (ops.len < 1 or ops.len > 2) return usage(ctx);
    const e = find(ops[0]) orelse return ctx.usage("Unrecognized variable `{s}'", .{ops[0]});
    if (!available(e)) return ctx.usage("Unrecognized variable `{s}'", .{ops[0]});
    if (isPathVar(e) != (ops.len == 2)) return usage(ctx);
    const path: ?[]const u8 = if (ops.len == 2) ops[1] else null;
    switch (try value(ctx, e, path)) {
        .text => |t| try ctx.out.print("{s}\n", .{t}),
        .undef => try ctx.out.writeAll("undefined\n"),
        .bad_path => |err| {
            ctx.warn("pathconf: {s}: {s}", .{ path.?, applet.errText(err) });
            return 3;
        },
    }
    return 0;
}

fn usage(ctx: *applet.Ctx) u8 {
    ctx.err.writeAll(usage_text) catch {};
    return 2;
}

// ------------------------------------------------------------------ tests

const misctest = @import("misctest.zig");

fn out1(f: *misctest.Fixture, args: []const []const u8) !struct { status: u8, text: []const u8 } {
    f.out.clearRetainingCapacity();
    f.err.clearRetainingCapacity();
    const st = try f.run(&run, args);
    return .{ .status = st, .text = std.mem.trimEnd(u8, f.stdout(), "\n") };
}

test "the machine's values: processors, page size, ARG_MAX, OPEN_MAX have the form" {
    const t = std.testing;
    var f: misctest.Fixture = undefined;
    f.init("");
    defer f.deinit();
    for ([_][]const u8{ "_NPROCESSORS_ONLN", "_NPROCESSORS_CONF", "NPROCESSORS_ONLN", "NPROCESSORS_CONF", "PAGESIZE", "PAGE_SIZE", "ARG_MAX", "CLK_TCK" }) |name| {
        const r = try out1(&f, &.{name});
        try t.expectEqual(@as(u8, 0), r.status);
        const n = try std.fmt.parseInt(u64, r.text, 10);
        try t.expect(n >= 1);
    }
    const onln = try std.fmt.parseInt(u64, (try out1(&f, &.{"_NPROCESSORS_ONLN"})).text, 10);
    const conf = try std.fmt.parseInt(u64, (try out1(&f, &.{"_NPROCESSORS_CONF"})).text, 10);
    try t.expect(conf >= onln);
    const page = try std.fmt.parseInt(u64, (try out1(&f, &.{"PAGESIZE"})).text, 10);
    try t.expectEqual(@as(u64, std.heap.pageSize()), page);
    try t.expectEqualStrings((try out1(&f, &.{"PAGESIZE"})).text, (try out1(&f, &.{"PAGE_SIZE"})).text);
    const arg = try std.fmt.parseInt(u64, (try out1(&f, &.{"ARG_MAX"})).text, 10);
    try t.expect(arg >= 4096);
    const open = try out1(&f, &.{"OPEN_MAX"});
    try t.expectEqual(@as(u8, 0), open.status);
    if (!std.mem.eql(u8, open.text, "undefined")) try t.expect((try std.fmt.parseInt(u64, open.text, 10)) >= 1);
}

test "the processor count agrees with nproc --all" {
    if (builtin.os.tag != .linux) return error.SkipZigTest;
    const t = std.testing;
    var f: misctest.Fixture = undefined;
    f.init("");
    defer f.deinit();
    const onln = try std.fmt.parseInt(u64, (try out1(&f, &.{"_NPROCESSORS_ONLN"})).text, 10);
    var g: misctest.Fixture = undefined;
    g.init("");
    defer g.deinit();
    try t.expectEqual(@as(u8, 0), try g.run(&@import("nproc.zig").run, &.{"--all"}));
    try t.expectEqual(try std.fmt.parseInt(u64, std.mem.trimEnd(u8, g.stdout(), "\n"), 10), onln);
}

test "a path variable needs a path, a system variable takes none" {
    const t = std.testing;
    var f: misctest.Fixture = undefined;
    f.init("");
    defer f.deinit();
    try t.expectEqual(@as(u8, 2), (try out1(&f, &.{"PATH_MAX"})).status);
    try t.expect(std.mem.startsWith(u8, f.stderr(), "Usage: getconf"));
    try t.expectEqual(@as(u8, 2), (try out1(&f, &.{ "ARG_MAX", "." })).status);
    try t.expectEqual(@as(u8, 2), (try out1(&f, &.{ "PATH_MAX", ".", "x" })).status);
    try t.expectEqual(@as(u8, 2), (try out1(&f, &.{})).status);
    const r = try out1(&f, &.{ "NAME_MAX", "." });
    try t.expectEqual(@as(u8, 0), r.status);
    try t.expectEqualStrings("255", r.text);
    const missing = try out1(&f, &.{ "NAME_MAX", "no-such-file" });
    try t.expectEqual(@as(u8, 3), missing.status);
    try t.expect(std.mem.indexOf(u8, f.stderr(), "pathconf: no-such-file: No such file or directory") != null);
    const pm = try out1(&f, &.{ "PATH_MAX", "no-such-file" });
    try t.expectEqual(@as(u8, 0), pm.status);
}

test "-a lists every name in the reference's format" {
    const t = std.testing;
    var f: misctest.Fixture = undefined;
    f.init("");
    defer f.deinit();
    const st = try f.run(&run, &.{"-a"});
    try t.expectEqual(@as(u8, 0), st);
    var lines: usize = 0;
    var it = std.mem.splitScalar(u8, f.stdout(), '\n');
    while (it.next()) |line| {
        if (line.len == 0) continue;
        lines += 1;
        try t.expect(line.len >= 36);
        try t.expectEqual(@as(u8, ' '), line[35]);
        try t.expect(line[0] != ' ');
    }
    try t.expect(lines > 300);
    try t.expect(std.mem.indexOf(u8, f.stdout(), "\nLONG_BIT                            64\n") != null);
    try t.expectEqual(@as(u8, 2), try f.run(&run, &.{ "-a", "x", "y" }));
}

test "Linux's values for the path variables, --help and -v" {
    const t = std.testing;
    var f: misctest.Fixture = undefined;
    f.init("");
    defer f.deinit();
    if (builtin.os.tag == .linux) {
        try t.expectEqualStrings("4096", (try out1(&f, &.{ "PATH_MAX", "." })).text);
        try t.expectEqualStrings("4096", (try out1(&f, &.{ "PIPE_BUF", "." })).text);
        try t.expectEqualStrings("255", (try out1(&f, &.{ "MAX_CANON", "." })).text);
        const link = (try out1(&f, &.{ "LINK_MAX", "." })).text;
        try t.expect(std.mem.eql(u8, link, "127") or std.mem.eql(u8, link, "65535"));
    }
    const h = try out1(&f, &.{"--help"});
    try t.expectEqual(@as(u8, 0), h.status);
    try t.expect(std.mem.startsWith(u8, h.text, "Usage: getconf [-v SPEC] VAR"));
    try t.expectEqual(@as(u8, 2), (try out1(&f, &.{"-v"})).status);
    try t.expectEqual(@as(u8, 2), (try out1(&f, &.{ "-v", "X" })).status);
    try t.expectEqualStrings("64", (try out1(&f, &.{ "-v", "X", "LONG_BIT" })).text);
}

extern "c" fn sysconf(name: c_int) c_long;

test "macOS: the constants agree with what the system answers" {
    if (builtin.os.tag != .macos) return error.SkipZigTest;
    const t = std.testing;
    var f: misctest.Fixture = undefined;
    f.init("");
    defer f.deinit();
    const sc = [_]struct { name: []const u8, id: c_int }{
        .{ .name = "ARG_MAX", .id = 1 },
        .{ .name = "CHILD_MAX", .id = 2 },
        .{ .name = "NGROUPS_MAX", .id = 4 },
        .{ .name = "OPEN_MAX", .id = 5 },
        .{ .name = "PAGESIZE", .id = 29 },
        .{ .name = "HOST_NAME_MAX", .id = 72 },
        .{ .name = "LOGIN_NAME_MAX", .id = 73 },
    };
    for (sc) |e| {
        const want = sysconf(e.id);
        const got = (try out1(&f, &.{e.name})).text;
        errdefer std.debug.print("{s}: the system says {d}, getconf {s}\n", .{ e.name, want, got });
        if (want < 0) {
            try t.expectEqualStrings("undefined", got);
        } else {
            const n = try std.fmt.parseInt(c_long, got, 10);
            if (std.mem.eql(u8, e.name, "OPEN_MAX") or std.mem.eql(u8, e.name, "CHILD_MAX")) {
                try t.expect(n >= 1);
            } else try t.expectEqual(want, n);
        }
    }
    const pc = [_]struct { name: []const u8, id: c_int }{
        .{ .name = "LINK_MAX", .id = 1 },
        .{ .name = "MAX_CANON", .id = 2 },
        .{ .name = "MAX_INPUT", .id = 3 },
        .{ .name = "NAME_MAX", .id = 4 },
        .{ .name = "PATH_MAX", .id = 5 },
        .{ .name = "PIPE_BUF", .id = 6 },
        .{ .name = "_POSIX_CHOWN_RESTRICTED", .id = 7 },
        .{ .name = "_POSIX_NO_TRUNC", .id = 8 },
        .{ .name = "_POSIX_VDISABLE", .id = 9 },
    };
    for (pc) |e| {
        const want = pathconf("/", e.id);
        const got = (try out1(&f, &.{ e.name, "/" })).text;
        errdefer std.debug.print("{s}: the system says {d}, getconf {s}\n", .{ e.name, want, got });
        if (want < 0) {
            try t.expectEqualStrings("undefined", got);
        } else {
            try t.expectEqual(want, try std.fmt.parseInt(c_long, got, 10));
        }
    }
}

test "Windows: the documented limits" {
    if (builtin.os.tag != .windows) return error.SkipZigTest;
    const t = std.testing;
    var f: misctest.Fixture = undefined;
    f.init("");
    defer f.deinit();
    for ([_][2][]const u8{
        .{ "ARG_MAX", "32767" },
        .{ "OPEN_MAX", "8192" },
        .{ "NGROUPS_MAX", "undefined" },
        .{ "CHILD_MAX", "undefined" },
        .{ "HOST_NAME_MAX", "255" },
        .{ "PAGESIZE", "4096" },
    }) |e| try t.expectEqualStrings(e[1], (try out1(&f, &.{e[0]})).text);
    for ([_][2][]const u8{
        .{ "PATH_MAX", "260" },
        .{ "NAME_MAX", "255" },
        .{ "LINK_MAX", "1023" },
        .{ "MAX_CANON", "undefined" },
        .{ "_POSIX_VDISABLE", "undefined" },
        .{ "POSIX2_SYMLINKS", "undefined" },
    }) |e| try t.expectEqualStrings(e[1], (try out1(&f, &.{ e[0], "." })).text);
}

test "getconf's cases" {
    try @import("casetest.zig").run(@embedFile("testdata/getconf.cases"), &run);
}
