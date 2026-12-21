//! nproc: the number of processors available to the program. Options:
//! --all (every processor of the machine, not only those this process may
//! use; the OMP_* variables are not read), --ignore=N (leave N out, but
//! never go below 1; a later --ignore replaces an earlier one). Without
//! --all the variables OMP_NUM_THREADS (a positive number, or a list of
//! them of which the first counts) and OMP_THREAD_LIMIT (a positive number
//! capping the result) decide first, as GNU nproc does. Unix: the CPUs the
//! process may run on (std's count); --all reads
//! /sys/devices/system/cpu/online on Linux. Windows: the logical processors.
const std = @import("std");
const builtin = @import("builtin");
const applet = @import("applet.zig");
const opts = @import("opts.zig");

fn parseCount(text: []const u8) ?u64 {
    var t = std.mem.trimStart(u8, text, " \t\n\r\x0b\x0c");
    if (t.len > 0 and t[0] == '+') t = t[1..];
    if (t.len == 0) return null;
    var v: u64 = 0;
    for (t) |c| {
        if (c < '0' or c > '9') return null;
        v = std.math.mul(u64, v, 10) catch return std.math.maxInt(u64);
        v = std.math.add(u64, v, c - '0') catch return std.math.maxInt(u64);
    }
    return v;
}

/// The first number of an OMP list that is a number; null for none or zero.
fn ompValue(text: []const u8) ?u64 {
    const first = text[0 .. std.mem.indexOfScalar(u8, text, ',') orelse text.len];
    const v = parseCount(first) orelse return null;
    return if (v > 0) v else null;
}

/// The number of CPUs in a list like "0-3,8,10-11".
fn countCpuList(text: []const u8) ?u64 {
    var total: u64 = 0;
    var it = std.mem.tokenizeAny(u8, text, ",\n");
    while (it.next()) |part| {
        if (std.mem.indexOfScalar(u8, part, '-')) |dash| {
            const a = parseCount(part[0..dash]) orelse return null;
            const b = parseCount(part[dash + 1 ..]) orelse return null;
            if (b < a) return null;
            total += b - a + 1;
        } else {
            _ = parseCount(part) orelse return null;
            total += 1;
        }
    }
    return if (total > 0) total else null;
}

fn processors(ctx: *applet.Ctx, all: bool) u64 {
    if (all and builtin.os.tag == .linux) {
        if (ctx.cwd.readFileAlloc(ctx.io, "/sys/devices/system/cpu/online", ctx.arena, .limited(1 << 16))) |text| {
            if (countCpuList(text)) |n| return n;
        } else |_| {}
    }
    return std.Thread.getCpuCount() catch 1;
}

pub fn run(ctx: *applet.Ctx, args: []const []const u8) anyerror!u8 {
    var p: opts.Parser = .{
        .args = args,
        .longs = &.{
            .{ .name = "all" },
            .{ .name = "ignore", .arg = true },
        },
    };
    var all = false;
    var ignore: u64 = 0;
    while (p.next(ctx.arena) catch |e| return p.report(ctx, e)) |o| {
        if (std.mem.eql(u8, o.long, "all")) {
            all = true;
        } else ignore = parseCount(o.arg.?) orelse return ctx.fail("invalid number: '{s}'", .{o.arg.?});
    }
    if (p.rest().len > 0) return ctx.fail("extra operand '{s}'", .{p.rest()[0]});
    var n: u64 = 0;
    if (!all) {
        if (ctx.env.get("OMP_NUM_THREADS")) |v| n = ompValue(v) orelse 0;
        if (n == 0) n = processors(ctx, false);
        if (ctx.env.get("OMP_THREAD_LIMIT")) |v| {
            if (parseCount(v)) |limit| if (limit > 0) {
                n = @min(n, limit);
            };
        }
    } else n = processors(ctx, true);
    n = if (ignore >= n) 1 else n - ignore;
    try ctx.out.print("{d}\n", .{n});
    return 0;
}

const misctest = @import("misctest.zig");

test "CPU lists" {
    const t = std.testing;
    try t.expectEqual(@as(?u64, 104), countCpuList("0-103\n"));
    try t.expectEqual(@as(?u64, 7), countCpuList("0-3,8,10-11"));
    try t.expectEqual(@as(?u64, 1), countCpuList("0"));
    try t.expectEqual(@as(?u64, null), countCpuList("x"));
    try t.expectEqual(@as(?u64, null), countCpuList(""));
}

test "the machine's count: at least one, --all at least as many, --ignore one fewer" {
    const t = std.testing;
    var f: misctest.Fixture = undefined;
    f.init("");
    defer f.deinit();
    try t.expectEqual(@as(u8, 0), try f.run(&run, &.{}));
    const n = try std.fmt.parseInt(u64, std.mem.trimEnd(u8, f.stdout(), "\n"), 10);
    try t.expect(n >= 1);
    f.out.clearRetainingCapacity();
    try t.expectEqual(@as(u8, 0), try f.run(&run, &.{"--all"}));
    const all = try std.fmt.parseInt(u64, std.mem.trimEnd(u8, f.stdout(), "\n"), 10);
    try t.expect(all >= n);
    f.out.clearRetainingCapacity();
    try t.expectEqual(@as(u8, 0), try f.run(&run, &.{"--ignore=1"}));
    const less = try std.fmt.parseInt(u64, std.mem.trimEnd(u8, f.stdout(), "\n"), 10);
    try t.expectEqual(if (n > 1) n - 1 else 1, less);
    f.out.clearRetainingCapacity();
    try t.expectEqual(@as(u8, 0), try f.run(&run, &.{ "--all", "--ignore", "0" }));
    try t.expectEqual(all, try std.fmt.parseInt(u64, std.mem.trimEnd(u8, f.stdout(), "\n"), 10));
}

test "nproc's cases" {
    try @import("casetest.zig").run(@embedFile("testdata/nproc.cases"), &run);
}
