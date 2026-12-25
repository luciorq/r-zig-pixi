//! stat: the metadata of files (GNU stat; not in POSIX).
//!
//! Options: -c FORMAT (--format=FORMAT), --printf=FORMAT, -L
//! (--dereference: follow symbolic links), -t (--terse). Not here, and
//! exit status 2 when given: -f (file system status) and --cached.
//!
//! FORMAT is text with `%` directives; -c ends each file's text with a
//! newline, --printf does not and reads backslash escapes (\a \b \e \f
//! \n \r \t \v \\ \" \NNN octal \xHH hex; any other is a warning and the
//! character itself). A directive is `%`, flags (`-` left, `+`, space,
//! `0`, `#`), a width, `.precision`, then the letter:
//!
//!     n name           N quoted name, "'a' -> 'target'" for a link
//!     s size           b blocks of 512      B 512      o preferred I/O size
//!     a mode, octal    A mode as -rwxr-xr-x   f raw mode, hex
//!     F file type      h links              i inode
//!     u g  owner, group numbers   U G  their names ("UNKNOWN" if none)
//!     d D  device, decimal and hex (with H or L before d: major or minor)
//!     r R  device type of a special file, decimal and hex (H, L as above)
//!     t T  major and minor of that, hex
//!     x y z  access, modify, change time as 2024-02-29 13:14:15.000000000 +0000
//!     X Y Z  the same in seconds since 1970
//!     w W  birth time, the same two ways ("-" and 0 when the system has none)
//!     C  the security context: "?" (there is none to read)
//!     %  a percent sign
//!
//! Any other letter prints `?`, as GNU. `%m` (mount point) is not done:
//! it is a message and exit status 2. Times are UTC (no zone database).
//! Without -c, --printf, -t the default text is GNU's multi-line one, in
//! the shape the uutils/GNU 9 stat prints (Device as `major,minor`); it
//! need not equal any version's byte for byte, -c and --printf do. A
//! file that cannot be examined is a message and status 1, the others are
//! still done. No operand is exit status 2.
//!
//! Windows, MSYS2's `.exe` rule (fsmode.exeFile, one function for every applet): `stat prog` is `prog.exe`
//!   when nothing is called `prog`, and says `prog`. Linux and macOS: `prog` is never `prog.exe`.
const std = @import("std");
const Io = std.Io;
const applet = @import("applet.zig");
const opts = @import("opts.zig");
const fsx = @import("fsx.zig");

const default_format = "  File: %\x01\n  Size: %-10s\tBlocks: %-10b IO Block: %-6o %F\nDevice: %Hd,%Ld\tInode: %-10i  Links: %h\n" ++
    "Access: (%04a/%10.10A)  Uid: (%5u/%8U)   Gid: (%5g/%8G)\nAccess: %x\nModify: %y\nChange: %z\n Birth: %w\n";
const default_device_format = "  File: %\x01\n  Size: %-10s\tBlocks: %-10b IO Block: %-6o %F\nDevice: %Hd,%Ld\tInode: %-10i  Links: %-5h Device type: %Hr,%Lr\n" ++
    "Access: (%04a/%10.10A)  Uid: (%5u/%8U)   Gid: (%5g/%8G)\nAccess: %x\nModify: %y\nChange: %z\n Birth: %w\n";
const terse_format = "%n %s %b %f %u %g %D %i %h %t %T %X %Y %Z %W %o\n";

const Flags = struct {
    minus: bool = false,
    plus: bool = false,
    space: bool = false,
    zero: bool = false,
    hash: bool = false,
    width: usize = 0,
    prec: ?usize = null,
};

const Item = struct {
    name: []const u8,
    info: fsx.Info,
    target: ?[]const u8,
};

const Radix = enum { dec, oct, hex };

/// `text` padded to the width, cut to the precision.
fn putString(w: *Io.Writer, f: Flags, text: []const u8) !void {
    const t = if (f.prec) |p| text[0..@min(p, text.len)] else text;
    const pad = if (f.width > t.len) f.width - t.len else 0;
    if (!f.minus) try w.splatByteAll(' ', pad);
    try w.writeAll(t);
    if (f.minus) try w.splatByteAll(' ', pad);
}

fn putNumber(w: *Io.Writer, f: Flags, value: i128, radix: Radix) !void {
    var buf: [48]u8 = undefined;
    const neg = value < 0;
    const mag: u128 = if (neg) @intCast(-value) else @intCast(value);
    const digits = switch (radix) {
        .dec => std.fmt.bufPrint(&buf, "{d}", .{mag}) catch unreachable,
        .oct => std.fmt.bufPrint(&buf, "{o}", .{mag}) catch unreachable,
        .hex => std.fmt.bufPrint(&buf, "{x}", .{mag}) catch unreachable,
    };
    var sign: []const u8 = "";
    if (neg) sign = "-" else if (radix == .dec and f.plus) sign = "+" else if (radix == .dec and f.space) sign = " ";
    var prefix: []const u8 = "";
    if (f.hash) switch (radix) {
        .oct => if (digits[0] != '0') {
            prefix = "0";
        },
        .hex => if (mag != 0) {
            prefix = "0x";
        },
        .dec => {},
    };
    const zeros = if (f.prec) |p| (if (p > digits.len) p - digits.len else 0) else 0;
    const len = sign.len + prefix.len + zeros + digits.len;
    const pad = if (f.width > len) f.width - len else 0;
    if (!f.minus and !(f.zero and f.prec == null)) try w.splatByteAll(' ', pad);
    try w.writeAll(sign);
    try w.writeAll(prefix);
    if (!f.minus and f.zero and f.prec == null) try w.splatByteAll('0', pad);
    try w.splatByteAll('0', zeros);
    try w.writeAll(digits);
    if (f.minus) try w.splatByteAll(' ', pad);
}

/// The name quoted as GNU stat's %N does in the C locale: in single
/// quotes, a quote inside as `'\''`, a control or non-ASCII byte as a
/// `$'\n'` piece (`'a'$'\n''b'`); a name that has a single quote and
/// nothing else the shell would act on is in double quotes instead
/// (`"it's"`), as ls shows it.
fn quote(arena: std.mem.Allocator, name: []const u8) ![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    var has_single = false;
    var plain_double = true;
    for (name) |c| {
        if (c == '\'') has_single = true;
        if (c < 0x20 or c >= 0x7f or c == '"' or c == '$' or c == '`' or c == '\\') plain_double = false;
    }
    if (has_single and plain_double) {
        try out.append(arena, '"');
        try out.appendSlice(arena, name);
        try out.append(arena, '"');
        return out.items;
    }
    // 'text' for printable runs, $'\ooo' for runs of control and high bytes
    var in_single = false;
    var in_dollar = false;
    if (name.len == 0) return "''";
    for (name) |c| {
        if (c < 0x20 or c >= 0x7f) {
            if (in_single) {
                try out.append(arena, '\'');
                in_single = false;
            }
            if (!in_dollar) {
                try out.appendSlice(arena, "$'");
                in_dollar = true;
            }
            try out.append(arena, '\\');
            switch (c) {
                7 => try out.append(arena, 'a'),
                8 => try out.append(arena, 'b'),
                9 => try out.append(arena, 't'),
                10 => try out.append(arena, 'n'),
                11 => try out.append(arena, 'v'),
                12 => try out.append(arena, 'f'),
                13 => try out.append(arena, 'r'),
                else => try out.print(arena, "{o:0>3}", .{c}),
            }
            continue;
        }
        if (in_dollar) {
            try out.append(arena, '\'');
            in_dollar = false;
        }
        if (!in_single) {
            try out.append(arena, '\'');
            in_single = true;
        }
        if (c == '\'') try out.appendSlice(arena, "'\\''") else try out.append(arena, c);
    }
    if (in_single or in_dollar) try out.append(arena, '\'');
    return out.items;
}

fn fileType(i: fsx.Info) []const u8 {
    return switch (i.kind) {
        .file => if (i.size == 0) "regular empty file" else "regular file",
        .directory => "directory",
        .sym_link => "symbolic link",
        .named_pipe => "fifo",
        .character_device => "character special file",
        .block_device => "block special file",
        .unix_domain_socket => "socket",
        else => "weird file",
    };
}

fn timeText(arena: std.mem.Allocator, t: ?fsx.Ts) ![]const u8 {
    const ts = t orelse return "-";
    const c = fsx.civil(ts.sec);
    return std.fmt.allocPrint(arena, "{d:0>4}-{d:0>2}-{d:0>2} {d:0>2}:{d:0>2}:{d:0>2}.{d:0>9} +0000", .{ @as(u32, @intCast(@max(c.year, 0))), c.month, c.day, c.hour, c.min, c.sec, ts.nsec });
}

const Unsupported = error{ Unsupported, InvalidDirective };

/// printf ignores `+` and a space on unsigned conversions, and so does stat for
/// the directives GNU prints as unsigned.
fn unsigned(f: Flags) Flags {
    var g = f;
    g.plus = false;
    g.space = false;
    return g;
}

fn directive(ctx: *applet.Ctx, names: *fsx.Names, w: *Io.Writer, f0: Flags, mod: u8, conv: u8, it: Item) !void {
    const i = it.info;
    const f = if (std.mem.indexOfScalar(u8, "afbBohiugdDrRtT", conv) != null) unsigned(f0) else f0;
    const arena = ctx.arena;
    switch (conv) {
        'n' => try putString(w, f, it.name),
        'N' => {
            const q = try quote(arena, it.name);
            if (it.target) |t| {
                const text = try std.fmt.allocPrint(arena, "{s} -> {s}", .{ q, try quote(arena, t) });
                try putString(w, f, text);
            } else try putString(w, f, q);
        },
        // the default text's name: bare when nothing in it needs quoting, else as %N
        1 => {
            if (it.target != null) return directive(ctx, names, w, f, mod, 'N', it);
            const bare = it.name.len > 0 and for (it.name) |c| {
                if (!(std.ascii.isAlphanumeric(c) or std.mem.indexOfScalar(u8, "_./+-,:@%=~", c) != null)) break false;
            } else true;
            try putString(w, f, if (bare) it.name else try quote(arena, it.name));
        },
        's' => try putNumber(w, f, i.size, .dec),
        'a' => try putNumber(w, f, i.mode & 0o7777, .oct),
        'A' => try putString(w, f, &fsx.modeString(i.mode)),
        'f' => try putNumber(w, f, i.mode, .hex),
        'F' => try putString(w, f, fileType(i)),
        'b' => try putNumber(w, f, i.blocks, .dec),
        'B' => try putNumber(w, f, 512, .dec),
        'o' => try putNumber(w, f, i.blksize, .dec),
        'h' => try putNumber(w, f, i.nlink, .dec),
        'i' => try putNumber(w, f, i.ino, .dec),
        'u' => try putNumber(w, f, i.uid, .dec),
        'g' => try putNumber(w, f, i.gid, .dec),
        'U' => try putString(w, f, names.user(ctx, i.uid) orelse "UNKNOWN"),
        'G' => try putString(w, f, names.groupName(ctx, i.gid) orelse "UNKNOWN"),
        'd' => try putNumber(w, f, switch (mod) {
            'H' => fsx.devMajor(i.dev),
            'L' => fsx.devMinor(i.dev),
            else => i.dev,
        }, .dec),
        'D' => try putNumber(w, f, i.dev, .hex),
        'r' => try putNumber(w, f, switch (mod) {
            'H' => fsx.devMajor(i.rdev),
            'L' => fsx.devMinor(i.rdev),
            else => i.rdev,
        }, .dec),
        'R' => try putNumber(w, f, i.rdev, .hex),
        't' => try putNumber(w, f, switch (mod) {
            'L' => fsx.devMinor(i.rdev),
            else => fsx.devMajor(i.rdev),
        }, if (mod == 0) Radix.hex else Radix.dec),
        'T' => try putNumber(w, f, fsx.devMinor(i.rdev), .hex),
        'x' => try putString(w, f, try timeText(arena, i.atime)),
        'y' => try putString(w, f, try timeText(arena, i.mtime)),
        'z' => try putString(w, f, try timeText(arena, i.ctime)),
        'w' => try putString(w, f, try timeText(arena, i.btime)),
        'X' => try putNumber(w, f, i.atime.sec, .dec),
        'Y' => try putNumber(w, f, i.mtime.sec, .dec),
        'Z' => try putNumber(w, f, i.ctime.sec, .dec),
        'W' => try putNumber(w, f, if (i.btime) |b| b.sec else 0, .dec),
        'C' => try putString(w, f, "?"),
        'm' => return error.Unsupported,
        // an unknown directive is a question mark, whatever its width
        else => try w.writeByte('?'),
    }
}

fn hexVal(c: u8) ?u8 {
    return std.fmt.charToDigit(c, 16) catch null;
}

/// One file through `format`: directives, and with `escapes` backslashes.
fn render(ctx: *applet.Ctx, names: *fsx.Names, w: *Io.Writer, format: []const u8, escapes: bool, it: Item) !void {
    var i: usize = 0;
    while (i < format.len) {
        const c = format[i];
        if (c == '\\' and escapes) {
            i += 1;
            if (i == format.len) {
                ctx.warn("warning: backslash at end of format", .{});
                try w.writeByte('\\');
                break;
            }
            const e = format[i];
            i += 1;
            switch (e) {
                'a' => try w.writeByte(7),
                'b' => try w.writeByte(8),
                'e' => try w.writeByte(27),
                'f' => try w.writeByte(12),
                'n' => try w.writeByte('\n'),
                'r' => try w.writeByte('\r'),
                't' => try w.writeByte('\t'),
                'v' => try w.writeByte(11),
                '\\' => try w.writeByte('\\'),
                '"' => try w.writeByte('"'),
                '0'...'7' => {
                    var v: u32 = e - '0';
                    var n: usize = 1;
                    while (n < 3 and i < format.len and format[i] >= '0' and format[i] <= '7') : (n += 1) {
                        v = v * 8 + (format[i] - '0');
                        i += 1;
                    }
                    try w.writeByte(@truncate(v));
                },
                'x' => {
                    var v: u32 = 0;
                    var n: usize = 0;
                    while (n < 2 and i < format.len and hexVal(format[i]) != null) : (n += 1) {
                        v = v * 16 + hexVal(format[i]).?;
                        i += 1;
                    }
                    if (n == 0) {
                        ctx.warn("warning: unrecognized escape '\\x'", .{});
                        try w.writeByte('x');
                    } else try w.writeByte(@truncate(v));
                },
                else => {
                    ctx.warn("warning: unrecognized escape '\\{c}'", .{e});
                    try w.writeByte(e);
                },
            }
            continue;
        }
        if (c != '%') {
            try w.writeByte(c);
            i += 1;
            continue;
        }
        i += 1;
        const spec_start = i;
        var f: Flags = .{};
        while (i < format.len) : (i += 1) switch (format[i]) {
            '-' => f.minus = true,
            '+' => f.plus = true,
            ' ' => f.space = true,
            '0' => f.zero = true,
            '#' => f.hash = true,
            else => break,
        };
        while (i < format.len and format[i] >= '0' and format[i] <= '9') : (i += 1) f.width = f.width *| 10 +| (format[i] - '0');
        if (i < format.len and format[i] == '.') {
            i += 1;
            var p: usize = 0;
            while (i < format.len and format[i] >= '0' and format[i] <= '9') : (i += 1) p = p *| 10 +| (format[i] - '0');
            f.prec = p;
        }
        if (i == format.len) {
            // a bare percent at the end is text; flags or a width and then nothing is not a directive
            if (i == spec_start) {
                try w.writeByte('%');
                break;
            }
            return error.InvalidDirective;
        }
        var mod: u8 = 0;
        if ((format[i] == 'H' or format[i] == 'L') and i + 1 < format.len) {
            mod = format[i];
            i += 1;
        }
        const conv = format[i];
        // H and L belong to d, r and t only: anywhere else a question mark, then the letter as text
        if (mod != 0 and std.mem.indexOfScalar(u8, "drt", conv) == null) {
            try w.writeByte('?');
            continue;
        }
        i += 1;
        if (conv == '%') {
            if (i - 1 != spec_start) return error.InvalidDirective;
            try w.writeByte('%');
            continue;
        }
        try directive(ctx, names, w, f, mod, conv, it);
    }
}

pub fn run(ctx: *applet.Ctx, args: []const []const u8) anyerror!u8 {
    var p: opts.Parser = .{
        .args = args,
        .shorts = "Ltc:",
        .longs = &.{
            .{ .name = "dereference", .short = 'L' },
            .{ .name = "terse", .short = 't' },
            .{ .name = "format", .arg = true, .short = 'c' },
            .{ .name = "printf", .arg = true },
        },
        .permute = true,
    };
    var follow = false;
    var format: ?[]const u8 = null;
    var escapes = false;
    var terse = false;
    while (p.next(ctx.arena) catch |e| return p.report(ctx, e)) |o| switch (o.short) {
        'L' => follow = true,
        't' => terse = true,
        'c' => {
            format = o.arg.?;
            escapes = false;
        },
        0 => {
            format = o.arg.?;
            escapes = true;
        },
        else => unreachable,
    };
    const operands = p.rest();
    if (operands.len == 0) return ctx.usage("missing operand", .{});

    var names: fsx.Names = .{};
    var status: u8 = 0;
    for (operands) |name| {
        const real = ctx.exe(name); // Windows: `prog` is `prog.exe` when that is all there is; the name stays as given
        const info = fsx.stat(ctx.io, ctx.arena, ctx.cwd, real, follow) catch |err| {
            status = ctx.fail("cannot stat '{s}': {s}", .{ name, applet.errText(err) });
            continue;
        };
        var target: ?[]const u8 = null;
        if (info.kind == .sym_link) {
            var buf: [Io.Dir.max_path_bytes]u8 = undefined;
            if (ctx.cwd.readLink(ctx.io, real, &buf)) |n| target = try ctx.arena.dupe(u8, buf[0..n]) else |_| {}
        }
        const it: Item = .{ .name = name, .info = info, .target = target };
        const text: []const u8 = if (format) |fm| fm else if (terse) terse_format else if (info.kind == .character_device or info.kind == .block_device) default_device_format else default_format;
        var line: Io.Writer.Allocating = .init(ctx.arena);
        render(ctx, &names, &line.writer, text, escapes, it) catch |e| switch (e) {
            error.Unsupported => return ctx.usage("unsupported format directive in '{s}'", .{text}),
            error.InvalidDirective => {
                status = ctx.fail("invalid directive in '{s}'", .{text});
                continue;
            },
            else => return e,
        };
        try ctx.out.writeAll(line.written());
        // -c ends the text with a newline; --printf and the built-in formats say their own
        if (format != null and !escapes) try ctx.out.writeByte('\n');
    }
    return status;
}

const testing = std.testing;

const Fixture = struct {
    arena_state: std.heap.ArenaAllocator,
    tmp: testing.TmpDir,
    env: std.process.Environ.Map,
    in: Io.Reader,
    out: Io.Writer.Allocating,
    err: Io.Writer.Allocating,
    ctx: applet.Ctx,

    fn init(f: *Fixture) !void {
        f.arena_state = .init(testing.allocator);
        const arena = f.arena_state.allocator();
        f.tmp = testing.tmpDir(.{ .iterate = true });
        f.env = .init(arena);
        f.in = .fixed("");
        f.out = .init(arena);
        f.err = .init(arena);
        f.ctx = .{ .io = testing.io, .arena = arena, .env = &f.env, .name = "stat", .in = &f.in, .out = &f.out.writer, .err = &f.err.writer, .cwd = f.tmp.dir };
    }

    fn deinit(f: *Fixture) void {
        f.tmp.cleanup();
        f.arena_state.deinit();
    }

    fn go(f: *Fixture, status: u8, args: []const []const u8) ![]const u8 {
        f.out.writer.end = 0;
        f.err.writer.end = 0;
        try testing.expectEqual(status, try run(&f.ctx, args));
        return try f.ctx.arena.dupe(u8, f.out.written());
    }
};

test "times, sizes and numbers of a file whose times we set" {
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    const io = testing.io;
    try f.tmp.dir.writeFile(io, .{ .sub_path = "f", .data = "hello\n" });
    {
        // 2024-02-29 13:14:15.5 UTC and 2000-03-01 00:00:00 UTC
        const at: Io.File.SetTimestamp = .{ .new = .{ .nanoseconds = 951868800 * std.time.ns_per_s } };
        const mt: Io.File.SetTimestamp = .{ .new = .{ .nanoseconds = 1709212455 * std.time.ns_per_s + 500000000 } };
        try @import("fsmode.zig").setTimes(&f.ctx, "f", at, mt, true);
        try @import("fsmode.zig").setPermsAt(io, f.tmp.dir, "f", 0o754);
    }
    try testing.expectEqualStrings("1709212455\n", try f.go(0, &.{ "-c", "%Y", "f" }));
    try testing.expectEqualStrings("951868800\n", try f.go(0, &.{ "-c", "%X", "f" }));
    try testing.expectEqualStrings("2024-02-29 13:14:15.500000000 +0000\n", try f.go(0, &.{ "-c", "%y", "f" }));
    try testing.expectEqualStrings("2000-03-01 00:00:00.000000000 +0000\n", try f.go(0, &.{ "-c", "%x", "f" }));
    try testing.expectEqualStrings("6 f\n", try f.go(0, &.{ "-c", "%s %n", "f" }));
    try testing.expectEqualStrings("regular file\n", try f.go(0, &.{ "-c", "%F", "f" }));
    try testing.expectEqualStrings("512\n", try f.go(0, &.{ "-c", "%B", "f" }));
    try testing.expectEqualStrings("1\n", try f.go(0, &.{ "-c", "%h", "f" }));
    // %b is in 512-byte blocks and at least 1 for a file with data (not for every file system, e.g. one that packs small files)
    const st = try fsx.stat(testing.io, f.ctx.arena, f.tmp.dir, "f", true);
    const bl = try f.go(0, &.{ "-c", "%b", "f" });
    try testing.expectEqualStrings(try std.fmt.allocPrint(f.ctx.arena, "{d}\n", .{st.blocks}), bl);
    if (@import("builtin").os.tag == .windows) {
        // a mode is the read-only attribute: 666 here (754 has the owner's write bit), 444 once it is set
        try testing.expectEqualStrings("666\n", try f.go(0, &.{ "-c", "%a", "f" }));
        try testing.expectEqualStrings("-rw-rw-rw-\n", try f.go(0, &.{ "-c", "%A", "f" }));
        try @import("fsmode.zig").setPermsAt(io, f.tmp.dir, "f", 0o444);
        try testing.expectEqualStrings("444 -r--r--r--\n", try f.go(0, &.{ "-c", "%a %A", "f" }));
        try @import("fsmode.zig").setPermsAt(io, f.tmp.dir, "f", 0o644);
    } else {
        try testing.expectEqualStrings("754\n", try f.go(0, &.{ "-c", "%a", "f" }));
        try testing.expectEqualStrings("-rwxr-xr--\n", try f.go(0, &.{ "-c", "%A", "f" }));
        try testing.expectEqualStrings("81ec\n", try f.go(0, &.{ "-c", "%f", "f" }));
        try testing.expectEqualStrings("0754|\n", try f.go(0, &.{ "-c", "%04a|", "f" }));
        try testing.expectEqualStrings("0754\n", try f.go(0, &.{ "-c", "%#a", "f" }));
    }
    // owner: the numbers are the process's own; names are looked up or UNKNOWN
    const ids = try f.go(0, &.{ "-c", "%u %g", "f" });
    try testing.expect(ids.len >= 4);
    const owner = try f.go(0, &.{ "-c", "%U %G", "f" });
    try testing.expect(owner.len >= 4);
    // the terse line has 16 fields, the default text has the labels
    const terse = try f.go(0, &.{ "-t", "f" });
    try testing.expectEqual(@as(usize, 16), std.mem.count(u8, terse, " ") + 1);
    try testing.expect(std.mem.startsWith(u8, terse, "f 6 "));
    try testing.expect(std.mem.indexOf(u8, terse, " 951868800 1709212455 ") != null);
    const text = try f.go(0, &.{"f"});
    try testing.expect(std.mem.startsWith(u8, text, "  File: f\n  Size: 6         \tBlocks: "));
    try testing.expect(std.mem.indexOf(u8, text, "regular file\nDevice: ") != null);
    try testing.expect(std.mem.indexOf(u8, text, "\nAccess: 2000-03-01 00:00:00.000000000 +0000\nModify: 2024-02-29 13:14:15.500000000 +0000\nChange: ") != null);
    try testing.expect(std.mem.endsWith(u8, text, "\n"));
}

test "--printf: escapes, no newline" {
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    try f.tmp.dir.writeFile(io_(), .{ .sub_path = "f", .data = "abc" });
    try testing.expectEqualStrings("3\n", try f.go(0, &.{ "--printf", "%s\\n", "f" }));
    try testing.expectEqualStrings("f\x00A\x41\t\\\"\x1b|3", try f.go(0, &.{ "--printf=%n\\0\\101\\x41\\t\\\\\\\"\\e|%s", "f" }));
    try testing.expectEqualStrings("33", try f.go(0, &.{ "--printf=%s", "f", "f" }));
}

fn io_() Io {
    return testing.io;
}

test "formats: widths, flags, %%, unknown, quoting" {
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    try f.tmp.dir.writeFile(io_(), .{ .sub_path = "f", .data = "abc" });
    // a double quote is not allowed in a Windows name
    const quoted = if (@import("builtin").os.tag == .windows) "it's a b" else "it's a \"b\"";
    try f.tmp.dir.writeFile(io_(), .{ .sub_path = quoted, .data = "" });
    try f.tmp.dir.writeFile(io_(), .{ .sub_path = "ab", .data = "" });
    try testing.expectEqualStrings("    3|3    |00003|+3| 3|3\n", try f.go(0, &.{ "-c", "%5s|%-5s|%05s|%+s|% s|%s", "f" }));
    try testing.expectEqualStrings("        f|f        |\n", try f.go(0, &.{ "-c", "%9n|%-9n|", "f" }));
    try testing.expectEqualStrings("ab|   a|\n", try f.go(0, &.{ "-c", "%.2n|%4.1n|", "ab" }));
    try testing.expectEqualStrings("100% f\n", try f.go(0, &.{ "-c", "100%% %n", "f" }));
    try testing.expectEqualStrings("? ?\n", try f.go(0, &.{ "-c", "%q %Q", "f" }));
    try testing.expectEqualStrings("f%\n", try f.go(0, &.{ "-c", "%n%", "f" }));
    try testing.expectEqualStrings("'f'\n", try f.go(0, &.{ "-c", "%N", "f" }));
    try testing.expectEqualStrings(if (@import("builtin").os.tag == .windows) "\"it's a b\"\n" else "'it'\\''s a \"b\"'\n", try f.go(0, &.{ "-c", "%N", quoted }));
    try testing.expectEqualStrings("0 0\n", try f.go(0, &.{ "-c", "%r %t", "f" }));
    try testing.expectEqualStrings("regular empty file\n", try f.go(0, &.{ "-c", "%F", quoted }));
    // unsupported directive: 2
    _ = try f.go(2, &.{ "-c", "%m", "f" });
    // missing file: 1, the next is still done
    const out = try f.go(1, &.{ "-c", "%s", "nope", "f" });
    try testing.expectEqualStrings("3\n", out);
    try testing.expect(f.err.written().len != 0);
    // errors of the command line
    _ = try f.go(2, &.{});
    _ = try f.go(2, &.{ "-c", "%s" });
    _ = try f.go(2, &.{ "-f", "f" });
    _ = try f.go(2, &.{"-c"});
    _ = try f.go(2, &.{"--bogus"});
}

test "quote" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    try testing.expectEqualStrings("'a b'", try quote(a, "a b"));
    try testing.expectEqualStrings("''", try quote(a, ""));
    try testing.expectEqualStrings("'a'$'\\n''b'", try quote(a, "a\nb"));
    try testing.expectEqualStrings("'a'$'\\t''b'", try quote(a, "a\tb"));
    try testing.expectEqualStrings("'a'$'\\001''b'", try quote(a, "a\x01b"));
    try testing.expectEqualStrings("'a'$'\\303''b'", try quote(a, "a\xc3b"));
    try testing.expectEqualStrings("\"it's\"", try quote(a, "it's"));
    try testing.expectEqualStrings("'it'\\''s \"x\"'", try quote(a, "it's \"x\""));
    try testing.expectEqualStrings("'it'\\''s'$'\\n''x'", try quote(a, "it's\nx"));
    try testing.expectEqualStrings("'a$b\"c'", try quote(a, "a$b\"c"));
}

test "links, directories and special files" {
    const builtin = @import("builtin");
    if (builtin.os.tag == .windows) return error.SkipZigTest;
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    const io = testing.io;
    try f.tmp.dir.writeFile(io, .{ .sub_path = "f", .data = "abcdef" });
    try f.tmp.dir.createDir(io, "d", .default_dir);
    try f.tmp.dir.symLink(io, "f", "lf", .{});
    try f.tmp.dir.symLink(io, "nowhere", "dang", .{});
    try testing.expectEqualStrings("symbolic link\n", try f.go(0, &.{ "-c", "%F", "lf" }));
    try testing.expectEqualStrings("regular file\n", try f.go(0, &.{ "-L", "-c", "%F", "lf" }));
    try testing.expectEqualStrings("regular file\n", try f.go(0, &.{ "--dereference", "-c", "%F", "lf" }));
    try testing.expectEqualStrings("'lf' -> 'f'\n", try f.go(0, &.{ "-c", "%N", "lf" }));
    try testing.expectEqualStrings("'lf'\n", try f.go(0, &.{ "-L", "-c", "%N", "lf" }));
    try testing.expectEqualStrings("'dang' -> 'nowhere'\n", try f.go(0, &.{ "-c", "%N", "dang" }));
    _ = try f.go(1, &.{ "-L", "-c", "%N", "dang" });
    try testing.expectEqualStrings("1\n", try f.go(0, &.{ "-c", "%s", "lf" }));
    try testing.expectEqualStrings("6\n", try f.go(0, &.{ "-c", "%s", "-L", "lf" }));
    try testing.expectEqualStrings("directory\n", try f.go(0, &.{ "-c", "%F", "d" }));
    if (builtin.os.tag == .linux) try testing.expectEqualStrings("lrwxrwxrwx\n", try f.go(0, &.{ "-c", "%A", "lf" }));
    const text = try f.go(0, &.{"lf"});
    try testing.expect(std.mem.startsWith(u8, text, "  File: 'lf' -> 'f'\n"));
    try testing.expect(std.mem.indexOf(u8, text, "symbolic link\n") != null);
    // a device file: /dev/null on systems that have it
    if (f.tmp.dir.statFile(io, "/dev/null", .{})) |_| {
        try testing.expectEqualStrings("character special file\n", try f.go(0, &.{ "-c", "%F", "/dev/null" }));
        try testing.expectEqualStrings("crw-rw-rw-\n", try f.go(0, &.{ "-c", "%A", "/dev/null" }));
        const dev = try f.go(0, &.{"/dev/null"});
        try testing.expect(std.mem.indexOf(u8, dev, "Device type: ") != null);
    } else |_| {}
}

test "stat's cases" {
    try @import("casetest.zig").run(@embedFile("testdata/stat.cases"), &run);
}
