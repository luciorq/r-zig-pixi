//! canonicalize-conda: the Zig port of canonicalize-conda.py (register
//! M-10; README.md has the rules). Same command line, same bytes:
//!
//!   canonicalize-conda --epoch SECONDS [--map OLD=NEW ...] PKG.conda...
//!
//! Each package is rewritten in place (a temporary file in its directory,
//! mode 0644, renamed over it) and "canonical <name>" printed. Payload
//! files are streamed; only the three rewritten info files are held in
//! memory.
const std = @import("std");
const mem = std.mem;
const Io = std.Io;
const Allocator = mem.Allocator;
const builtin = @import("builtin");

const text = @import("text.zig");
const pyjson = @import("pyjson.zig");
const tar = @import("tar.zig");
const zip = @import("zip.zig");
const zstd = @import("zstd.zig");

pub const version = "0.1.0";

const max_epoch: u64 = 253402300799;

fn allDigits(s: []const u8) bool {
    for (s) |c| if (c < '0' or c > '9') return false;
    return true;
}

fn usage() u8 {
    std.debug.print("usage: canonicalize-conda --epoch SECONDS [--map OLD=NEW ...] PKG.conda...\n", .{});
    return 2;
}

pub fn main(init: std.process.Init) !u8 {
    const arena = init.arena.allocator();
    const io = init.io;
    const args = try init.minimal.args.toSlice(arena);

    var epoch: ?u64 = null;
    var map_args: std.ArrayList([]const u8) = .empty;
    var pkgs: std.ArrayList([]const u8) = .empty;
    var i: usize = 1;
    while (i < args.len) : (i += 1) {
        const x = args[i];
        if (mem.eql(u8, x, "--version")) {
            var vb: [16]u8 = undefined;
            std.debug.print("canonicalize-conda {s} (libzstd {s})\n", .{ version, zstd.version(&vb) });
            return 0;
        }
        const val = optValue(args, &i, "--epoch") orelse optValue(args, &i, "--map");
        if (mem.startsWith(u8, x, "--epoch")) {
            const v = val orelse return usage();
            // digits only; up to 9999-12-31T23:59:59Z, the last time
            // the reference's datetime can print
            const e = if (v.len > 0 and allDigits(v)) std.fmt.parseInt(u64, v, 10) catch null else null;
            if (e == null or e.? > max_epoch) {
                std.debug.print("canonicalize-conda: --epoch: not a number of seconds from 0 to {d}: {s}\n", .{ max_epoch, v });
                return 2;
            }
            epoch = e;
        } else if (mem.startsWith(u8, x, "--map")) {
            try map_args.append(arena, val orelse return usage());
        } else if (mem.startsWith(u8, x, "-") and x.len > 1) {
            return usage();
        } else try pkgs.append(arena, x);
    }
    const ep = epoch orelse return usage();
    if (pkgs.items.len == 0) return usage();
    const maps = text.parseMaps(arena, map_args.items) catch {
        std.debug.print("canonicalize-conda: bad --map (OLD=NEW)\n", .{});
        return 2;
    };

    var stdout_buf: [256]u8 = undefined;
    var stdout = Io.File.stdout().writer(io, &stdout_buf);
    for (pkgs.items) |p| {
        var pa = std.heap.ArenaAllocator.init(std.heap.page_allocator);
        defer pa.deinit();
        canonicalize(pa.allocator(), io, p, ep, maps) catch |err| {
            std.debug.print("canonicalize-conda: {s}: {t}\n", .{ p, err });
            return 1;
        };
        try stdout.interface.print("canonical {s}\n", .{std.fs.path.basename(p)});
        try stdout.interface.flush();
    }
    return 0;
}

/// `--opt VALUE` or `--opt=VALUE` at args[i.*]; advances i past VALUE
fn optValue(args: []const []const u8, i: *usize, opt: []const u8) ?[]const u8 {
    const x = args[i.*];
    if (mem.eql(u8, x, opt)) {
        if (i.* + 1 >= args.len) return null;
        i.* += 1;
        return args[i.*];
    }
    if (mem.startsWith(u8, x, opt) and x.len > opt.len and x[opt.len] == '=') return x[opt.len + 1 ..];
    return null;
}

const Ctx = struct {
    a: Allocator,
    epoch: u64,
    maps: []const text.Map,
};

pub fn canonicalize(a: Allocator, io: Io, path: []const u8, epoch: u64, maps: []const text.Map) !void {
    const cwd = Io.Dir.cwd();
    const in = try cwd.openFile(io, path, .{});
    var in_open = true;
    defer if (in_open) in.close(io);
    const ents = try zip.entries(a, io, in);

    const dir_name = std.fs.path.dirname(path) orelse ".";
    var rnd: [8]u8 = undefined;
    io.random(&rnd);
    const tmp = try std.fmt.allocPrint(a, "{s}{c}.{s}.{x}.conda.tmp", .{ dir_name, std.fs.path.sep, std.fs.path.basename(path), rnd });
    const out = try cwd.createFile(io, tmp, .{ .exclusive = true });
    var done = false;
    defer if (!done) {
        out.close(io);
        cwd.deleteFile(io, tmp) catch {};
    };

    var wbuf: [1 << 16]u8 = undefined;
    var zw = zip.ZipWriter.init(a, io, out, &wbuf);
    const ctx: Ctx = .{ .a = a, .epoch = epoch, .maps = maps };
    for (ents) |e| {
        try zw.begin(e.name);
        var er: zip.EntryReader = .{ .io = io, .f = in, .e = e };
        if (mem.endsWith(u8, e.name, ".tar.zst")) {
            try canonTarZst(ctx, &er, &zw);
        } else {
            var buf: [1 << 16]u8 = undefined;
            while (true) {
                const k = try er.read(&buf);
                if (k == 0) break;
                try zw.write(buf[0..k]);
            }
        }
        try zw.end();
    }
    try zw.finish();
    if (builtin.os.tag != .windows) try out.setPermissions(io, .fromMode(0o644));
    out.close(io);
    done = true;
    // closed before the rename, as the reference: Windows cannot replace
    // an open file on every file system
    in.close(io);
    in_open = false;
    errdefer cwd.deleteFile(io, tmp) catch {};
    try cwd.rename(tmp, cwd, path, io);
}

fn entryRead(ctx: *anyopaque, buf: []u8) anyerror!usize {
    const r: *zip.EntryReader = @ptrCast(@alignCast(ctx));
    return r.read(buf);
}

fn decRead(ctx: *anyopaque, buf: []u8) anyerror!usize {
    const d: *zstd.Decoder = @ptrCast(@alignCast(ctx));
    return d.read(buf);
}

fn zipWrite(ctx: *anyopaque, bytes: []const u8) anyerror!void {
    const z: *zip.ZipWriter = @ptrCast(@alignCast(ctx));
    return z.write(bytes);
}

fn encWrite(ctx: *anyopaque, bytes: []const u8) anyerror!void {
    const e: *zstd.Encoder = @ptrCast(@alignCast(ctx));
    return e.write(bytes);
}

/// The names whose bytes rewrite_text changes.
const Rewrite = enum { index, about, recipe };
fn rewriteKind(name: []const u8) ?Rewrite {
    if (mem.eql(u8, name, "info/index.json")) return .index;
    if (mem.eql(u8, name, "info/about.json")) return .about;
    if (mem.eql(u8, name, "info/recipe/rendered_recipe.yaml")) return .recipe;
    return null;
}

fn canonTarZst(ctx: Ctx, er: *zip.EntryReader, zw: *zip.ZipWriter) !void {
    const a = ctx.a;
    var dec = try zstd.Decoder.init(a, .{ .ctx = er, .readFn = entryRead });
    defer dec.deinit(a);
    var enc = try zstd.Encoder.init(a, .{ .ctx = zw, .writeFn = zipWrite });
    defer enc.deinit(a);
    var tr: tar.Reader = .{ .a = a, .src = .{ .ctx = &dec, .readFn = decRead } };
    var tw: tar.Writer = .{ .a = a, .ctx = &enc, .writeFn = encWrite };
    var buf: [1 << 16]u8 = undefined;
    while (try tr.next()) |m0| {
        var m = m0;
        const is_file = m.type == '0' or m.type == 0 or m.type == '7';
        if (!is_file) {
            try tw.header(m, ctx.epoch);
            continue;
        }
        if (rewriteKind(m.name)) |kind| {
            const data = try tr.readAllData();
            const new = switch (kind) {
                .index => try pyjson.rewriteIndex(a, data, ctx.epoch * 1000),
                .about, .recipe => blk: {
                    if (!std.unicode.utf8ValidateSlice(data)) {
                        std.debug.print("canonicalize-conda: {s} is not UTF-8\n", .{m.name});
                        return error.BadText;
                    }
                    break :blk try text.rewrite(a, data, ctx.maps, ctx.epoch, kind == .recipe);
                },
            };
            m.size = @intCast(new.len);
            try tw.header(m, ctx.epoch);
            try tw.data(new);
            try tw.pad(new.len);
        } else {
            try tw.header(m, ctx.epoch);
            var n: u64 = 0;
            while (true) {
                const k = try tr.readData(&buf);
                if (k == 0) break;
                try tw.data(buf[0..k]);
                n += k;
            }
            try tw.pad(n);
        }
    }
    try tw.finish();
    try enc.finish();
    // the rest of the zstd stream (after the tar's end) is read, as
    // ZstdFile does when tarfile closes: a truncated frame is an error
    while (try dec.read(&buf) != 0) {}
}
