//! uname: what the system says it is. Options: -s (kernel name, the
//! default), -n (node name), -r (kernel release), -v (kernel version),
//! -m (machine), -p (processor), -i (hardware platform), -o (operating
//! system), -a (all of them: -p and -i only when known, as GNU), long
//! names --kernel-name, --nodename, --kernel-release, --kernel-version,
//! --machine, --processor, --hardware-platform, --operating-system, --all.
//! The fields are printed in that fixed order whatever the options' order.
//!
//! Unix: the uname system call; -p is "arm" or "i386" on macOS and
//! "unknown" elsewhere, -i is "unknown", -o is "GNU/Linux" on Linux,
//! "Darwin" on macOS. Windows answers as the MINGW64 shell of MSYS2 (the one
//! Rtools starts), because the configure scripts of R packages decide on it:
//! autoconf's config.guess knows MINGW64_NT-* and not "Windows_NT", and hand
//! written scripts accept only *MINGW*, *MSYS* or *CYGWIN*. -s is
//! "MINGW64_NT-MAJOR.MINOR-BUILD" (for example MINGW64_NT-10.0-26100), made of the
//! numbers from RtlGetVersion that -r ("MAJOR.MINOR") and -v (BUILD) print;
//! -n is the COMPUTERNAME variable ("localhost" when it is not set); -m the CPU
//! architecture (x86_64 or aarch64, from which config.guess makes
//! <machine>-pc-mingw64); -o "Msys", as MSYS2's uname prints it. (Git for
//! Windows' bash, probed on a real machine, says MSYS_NT-10.0-22621 for -s,
//! the same numbers; Rtools' own shell is the MINGW64 one.)
const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;
const applet = @import("applet.zig");
const opts = @import("opts.zig");

pub const Info = struct {
    sysname: []const u8,
    nodename: []const u8,
    release: []const u8,
    version: []const u8,
    machine: []const u8,
    processor: []const u8 = "unknown",
    platform: []const u8 = "unknown",
    os: []const u8,
};

const Flags = packed struct { s: bool = false, n: bool = false, r: bool = false, v: bool = false, m: bool = false, p: bool = false, i: bool = false, o: bool = false };

pub fn run(ctx: *applet.Ctx, args: []const []const u8) anyerror!u8 {
    var p: opts.Parser = .{
        .args = args,
        .shorts = "asnrvmpio",
        .longs = &.{
            .{ .name = "all", .short = 'a' },
            .{ .name = "kernel-name", .short = 's' },
            .{ .name = "nodename", .short = 'n' },
            .{ .name = "kernel-release", .short = 'r' },
            .{ .name = "kernel-version", .short = 'v' },
            .{ .name = "machine", .short = 'm' },
            .{ .name = "processor", .short = 'p' },
            .{ .name = "hardware-platform", .short = 'i' },
            .{ .name = "operating-system", .short = 'o' },
        },
    };
    var f: Flags = .{};
    var all = false;
    while (p.next(ctx.arena) catch |e| return p.report(ctx, e)) |o| switch (o.short) {
        'a' => all = true,
        's' => f.s = true,
        'n' => f.n = true,
        'r' => f.r = true,
        'v' => f.v = true,
        'm' => f.m = true,
        'p' => f.p = true,
        'i' => f.i = true,
        else => f.o = true,
    };
    if (p.rest().len > 0) return ctx.usage("extra operand '{s}'", .{p.rest()[0]});
    const info = try systemInfo(ctx);
    if (all) f = .{ .s = true, .n = true, .r = true, .v = true, .m = true, .p = !std.mem.eql(u8, info.processor, "unknown"), .i = !std.mem.eql(u8, info.platform, "unknown"), .o = true };
    if (@as(u8, @bitCast(f)) == 0) f.s = true;
    try render(ctx.out, info, f);
    return 0;
}

fn render(out: *Io.Writer, info: Info, f: Flags) !void {
    var first = true;
    inline for (.{ .{ "s", "sysname" }, .{ "n", "nodename" }, .{ "r", "release" }, .{ "v", "version" }, .{ "m", "machine" }, .{ "p", "processor" }, .{ "i", "platform" }, .{ "o", "os" } }) |fld| {
        if (@field(f, fld[0])) {
            if (!first) try out.writeByte(' ');
            first = false;
            try out.writeAll(@field(info, fld[1]));
        }
    }
    try out.writeByte('\n');
}

const has_uname = switch (builtin.os.tag) {
    .linux, .macos, .ios, .tvos, .watchos, .visionos, .freebsd, .netbsd, .openbsd, .dragonfly, .illumos, .serenity => true,
    else => false,
};

fn machineName() []const u8 {
    return switch (builtin.cpu.arch) {
        .x86_64 => "x86_64",
        .aarch64 => "aarch64",
        .x86 => "i686",
        .arm => "armv7l",
        else => @tagName(builtin.cpu.arch),
    };
}

/// `uname -s` on Windows: MINGW64_NT-MAJOR.MINOR-BUILD.
pub fn windowsSysname(arena: std.mem.Allocator, major: u32, minor: u32, build: u32) std.mem.Allocator.Error![]const u8 {
    return std.fmt.allocPrint(arena, "MINGW64_NT-{d}.{d}-{d}", .{ major, minor, build });
}

fn systemInfo(ctx: *applet.Ctx) !Info {
    if (comptime has_uname) {
        const u = std.posix.uname();
        const sysname = try ctx.arena.dupe(u8, std.mem.sliceTo(&u.sysname, 0));
        var processor: []const u8 = "unknown";
        if (builtin.os.tag.isDarwin()) processor = if (builtin.cpu.arch == .aarch64) "arm" else "i386";
        return .{
            .sysname = sysname,
            .nodename = try ctx.arena.dupe(u8, std.mem.sliceTo(&u.nodename, 0)),
            .release = try ctx.arena.dupe(u8, std.mem.sliceTo(&u.release, 0)),
            .version = try ctx.arena.dupe(u8, std.mem.sliceTo(&u.version, 0)),
            .machine = try ctx.arena.dupe(u8, std.mem.sliceTo(&u.machine, 0)),
            .processor = processor,
            .os = switch (builtin.os.tag) {
                .linux => "GNU/Linux",
                .macos => "Darwin",
                else => sysname,
            },
        };
    }
    if (builtin.os.tag == .windows) {
        var v: std.os.windows.RTL_OSVERSIONINFOW = undefined;
        v.dwOSVersionInfoSize = @sizeOf(std.os.windows.RTL_OSVERSIONINFOW);
        _ = std.os.windows.ntdll.RtlGetVersion(&v);
        return .{
            .sysname = try windowsSysname(ctx.arena, v.dwMajorVersion, v.dwMinorVersion, v.dwBuildNumber),
            .nodename = ctx.env.get("COMPUTERNAME") orelse "localhost",
            .release = try std.fmt.allocPrint(ctx.arena, "{d}.{d}", .{ v.dwMajorVersion, v.dwMinorVersion }),
            .version = try std.fmt.allocPrint(ctx.arena, "{d}", .{v.dwBuildNumber}),
            .machine = machineName(),
            .os = "Msys",
        };
    }
    return .{ .sysname = @tagName(builtin.os.tag), .nodename = "localhost", .release = "unknown", .version = "unknown", .machine = machineName(), .os = @tagName(builtin.os.tag) };
}

const misctest = @import("misctest.zig");

test "render: order, selection and spacing" {
    const t = std.testing;
    var buf: [256]u8 = undefined;
    var w: Io.Writer = .fixed(&buf);
    const info: Info = .{ .sysname = "Linux", .nodename = "box", .release = "6.1", .version = "#1 SMP", .machine = "x86_64", .os = "GNU/Linux" };
    try render(&w, info, .{ .s = true });
    try render(&w, info, .{ .o = true, .n = true });
    try render(&w, info, .{ .s = true, .n = true, .r = true, .v = true, .m = true, .p = true, .i = true, .o = true });
    try t.expectEqualStrings("Linux\nbox GNU/Linux\nLinux box 6.1 #1 SMP x86_64 unknown unknown GNU/Linux\n", w.buffered());
}

test "uname: the default is -s, -a starts with it and has the other fields" {
    const t = std.testing;
    var f: misctest.Fixture = undefined;
    f.init("");
    defer f.deinit();
    try t.expectEqual(@as(u8, 0), try f.run(&run, &.{}));
    const s = f.stdout();
    try t.expect(s.len > 1 and s[s.len - 1] == '\n');
    const name = s[0 .. s.len - 1];
    if (builtin.os.tag == .linux) try t.expectEqualStrings("Linux", name);
    if (builtin.os.tag == .windows) try t.expect(std.mem.startsWith(u8, name, "MINGW64_NT-"));
    f.out.clearRetainingCapacity();
    try t.expectEqual(@as(u8, 0), try f.run(&run, &.{"-a"}));
    try t.expect(std.mem.startsWith(u8, f.stdout(), name));
    try t.expect(std.mem.count(u8, f.stdout(), " ") >= 4);
    f.out.clearRetainingCapacity();
    try t.expectEqual(@as(u8, 0), try f.run(&run, &.{ "-m", "-s" }));
    try t.expect(std.mem.startsWith(u8, f.stdout(), name));
    f.out.clearRetainingCapacity();
    try t.expectEqual(@as(u8, 0), try f.run(&run, &.{"-m"}));
    const m = f.stdout();
    try t.expect(m.len > 1);
    switch (builtin.cpu.arch) {
        .x86_64 => try t.expect(std.mem.eql(u8, m, "x86_64\n") or std.mem.eql(u8, m, "amd64\n")),
        .aarch64 => try t.expect(std.mem.eql(u8, m, "aarch64\n") or std.mem.eql(u8, m, "arm64\n")),
        else => {},
    }
}

test "windowsSysname: MINGW64_NT-MAJOR.MINOR-BUILD, on every OS" {
    const t = std.testing;
    var arena_state: std.heap.ArenaAllocator = .init(t.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    try t.expectEqualStrings("MINGW64_NT-10.0-26100", try windowsSysname(arena, 10, 0, 26100));
    try t.expectEqualStrings("MINGW64_NT-10.0-22621", try windowsSysname(arena, 10, 0, 22621));
    try t.expectEqualStrings("MINGW64_NT-6.3-9600", try windowsSysname(arena, 6, 3, 9600));
}

test "uname: Windows answers" {
    if (builtin.os.tag != .windows) return error.SkipZigTest;
    const t = std.testing;
    var f: misctest.Fixture = undefined;
    f.init("");
    defer f.deinit();
    try f.env.put("COMPUTERNAME", "WINBOX");
    try t.expectEqual(@as(u8, 0), try f.run(&run, &.{ "-n", "-o" }));
    try t.expectEqualStrings("WINBOX Msys\n", f.stdout());
    // -s is made of the numbers -r and -v print
    f.out.clearRetainingCapacity();
    try t.expectEqual(@as(u8, 0), try f.run(&run, &.{ "-s", "-r", "-v" }));
    var it = std.mem.tokenizeScalar(u8, std.mem.trimEnd(u8, f.stdout(), "\n"), ' ');
    const sys = it.next().?;
    const rel = it.next().?;
    const ver = it.next().?;
    try t.expect(it.next() == null);
    const want = try std.fmt.allocPrint(t.allocator, "MINGW64_NT-{s}-{s}", .{ rel, ver });
    defer t.allocator.free(want);
    try t.expectEqualStrings(want, sys);
    // config.guess takes the machine and MINGW64_NT-* for <machine>-pc-mingw64
    f.out.clearRetainingCapacity();
    try t.expectEqual(@as(u8, 0), try f.run(&run, &.{}));
    try t.expect(std.mem.startsWith(u8, f.stdout(), "MINGW64_NT-10.0-"));
}

test "uname's cases" {
    try @import("casetest.zig").run(@embedFile("testdata/uname.cases"), &run);
}
