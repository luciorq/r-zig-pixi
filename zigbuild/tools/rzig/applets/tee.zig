//! tee: stdin to stdout and to each file (POSIX.1-2024 tee, with GNU's
//! -p). Options: -a (append instead of truncating), -i (accepted: rzig's
//! applets have no signals to ignore), -p and --output-error[=MODE]
//! (warn, warn-nopipe, exit, exit-nopipe: with exit the first file that
//! fails to take the data ends tee; the others, and plain -p, carry on
//! without it), --append, --ignore-interrupts. `-` is a file called `-`,
//! as POSIX has it. A file that cannot be opened or written gets a
//! message and the exit status 1; stdout and the other files still get
//! the data.
const std = @import("std");
const applet = @import("applet.zig");
const opts = @import("opts.zig");
const t1io = @import("t1io.zig");
const Io = std.Io;

const longs = [_]opts.Long{
    .{ .name = "append", .short = 'a' },
    .{ .name = "ignore-interrupts", .short = 'i' },
    .{ .name = "output-error", .arg = true, .short = 'p' },
};

const Out = struct { name: []const u8, file: Io.File, w: Io.File.Writer, ok: bool = true };

/// `--output-error` alone takes no argument (the parser's long options
/// always do), so it becomes its default, `--output-error=warn-nopipe`.
fn bareOutputError(arena: std.mem.Allocator, args: []const []const u8) ![]const []const u8 {
    var out: std.ArrayList([]const u8) = .empty;
    var ends = false;
    for (args) |a| {
        if (!ends and std.mem.eql(u8, a, "--")) ends = true;
        try out.append(arena, if (!ends and std.mem.eql(u8, a, "--output-error")) "--output-error=warn-nopipe" else a);
    }
    return out.items;
}

pub fn run(ctx: *applet.Ctx, args: []const []const u8) anyerror!u8 {
    const argv = try bareOutputError(ctx.arena, args);
    var p: opts.Parser = .{ .args = argv, .shorts = "aip", .longs = &longs, .permute = true };
    var append = false;
    var exit_on_error = false;
    while (p.next(ctx.arena) catch |e| return p.report(ctx, e)) |o| switch (o.short) {
        'a' => append = true,
        'i' => {},
        'p' => if (o.arg) |mode| {
            if (std.mem.eql(u8, mode, "exit") or std.mem.eql(u8, mode, "exit-nopipe")) {
                exit_on_error = true;
            } else if (!std.mem.eql(u8, mode, "warn") and !std.mem.eql(u8, mode, "warn-nopipe")) {
                return ctx.fail("invalid argument '{s}' for '--output-error'", .{mode});
            }
        },
        else => unreachable,
    };
    var status: u8 = 0;
    var outs: std.ArrayList(*Out) = .empty;
    defer for (outs.items) |o| o.file.close(ctx.io);
    for (p.rest()) |name| {
        const f = ctx.cwd.createFile(ctx.io, ctx.operand(name), .{ .truncate = !append }) catch |err| {
            status = ctx.fail("{s}: {s}", .{ name, applet.errText(err) });
            if (exit_on_error) return status;
            continue;
        };
        const o = try ctx.arena.create(Out);
        const buf = try ctx.arena.alloc(u8, t1io.buf_size);
        o.* = .{ .name = name, .file = f, .w = undefined };
        // appending: write after what is there (a positional writer
        // starting at the end); else write from the start
        const end: ?u64 = if (append) f.length(ctx.io) catch null else null;
        if (end) |e| {
            o.w = f.writer(ctx.io, buf);
            o.w.pos = e;
        } else o.w = f.writerStreaming(ctx.io, buf);
        try outs.append(ctx.arena, o);
    }

    var stdin: t1io.Source = .{};
    try stdin.open(ctx, "-", try ctx.arena.alloc(u8, t1io.buf_size));
    while (true) {
        const b = (t1io.chunk(stdin.r) catch return ctx.fail("read error", .{})) orelse break;
        try ctx.out.writeAll(b);
        for (outs.items) |o| {
            if (!o.ok) continue;
            o.w.interface.writeAll(b) catch {
                status = failed(ctx, o);
                if (exit_on_error) return status;
            };
        }
        stdin.r.toss(b.len);
    }
    for (outs.items) |o| {
        if (!o.ok) continue;
        o.w.interface.flush() catch {
            status = failed(ctx, o);
            if (exit_on_error) return status;
        };
    }
    return status;
}

fn failed(ctx: *applet.Ctx, o: *Out) u8 {
    o.ok = false;
    return ctx.fail("{s}: {s}", .{ o.name, applet.errText(o.w.err orelse error.InputOutput) });
}

test "tee's cases" {
    try @import("casetest.zig").run(@embedFile("testdata/tee.cases"), &run);
}
