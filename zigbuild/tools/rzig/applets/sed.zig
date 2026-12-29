//! sed: the stream editor, POSIX.1-2024 with the GNU extensions that
//! configure scripts, makefiles and R's scripts use. The script is parsed
//! completely (sed_parse.zig) before any input is read, then run over the
//! files (sed_exec.zig); sed_re.zig turns sed's escapes into bytes before
//! a regular expression reaches regex.zig.
//!
//! Options: -n, --quiet, --silent; -e SCRIPT, --expression=SCRIPT (several
//! are joined by newlines, with -f in the order given); -f FILE,
//! --file=FILE (`-` is the standard input); -E, -r, --regexp-extended;
//! -i[SUFFIX], --in-place[=SUFFIX] (each file is edited through a
//! temporary file in its directory, keeping its mode; a `*` in the suffix
//! stands for the file's name; implies -s); -s, --separate; -z,
//! --null-data (lines end in NUL); -l N, --line-length=N (the width of
//! `l`); -u, --unbuffered (the output is flushed after every cycle); -b,
//! --binary and --posix (accepted: every byte is binary, and the GNU
//! extensions stay on);
//! --sandbox (e, r, w are errors); --help, --version. The script is the
//! first operand when there is no -e or -f; the options may come after
//! the operands. Not taken, exit status 2: --debug, --follow-symlinks, and
//! the script's `e` command and `s` flag `e` (they run a shell).
//!
//! Exit status: 0; 1 for a bad script; 4 for a label that is not there, a
//! -f or `w` file that cannot be opened, and graver input or output
//! failures; 2 when an input file could not be read (the others are still
//! processed); the code of `q` and `Q`; 2 for a command line sed does not
//! take (no script, an unknown option, -i with no files).
const std = @import("std");
const applet = @import("applet.zig");
const opts = @import("opts.zig");
const sed_parse = @import("sed_parse.zig");
const sed_exec = @import("sed_exec.zig");

const longs = [_]opts.Long{
    .{ .name = "expression", .arg = true, .short = 'e' },
    .{ .name = "file", .arg = true, .short = 'f' },
    .{ .name = "line-length", .arg = true, .short = 'l' },
    .{ .name = "quiet", .short = 'n' },
    .{ .name = "silent", .short = 'n' },
    .{ .name = "regexp-extended", .short = 'E' },
    .{ .name = "separate", .short = 's' },
    .{ .name = "unbuffered", .short = 'u' },
    .{ .name = "null-data", .short = 'z' },
    .{ .name = "binary", .short = 'b' },
    .{ .name = "posix" },
    .{ .name = "debug" },
    .{ .name = "sandbox" },
    .{ .name = "follow-symlinks" },
    .{ .name = "help" },
    .{ .name = "version" },
};

const usage_text =
    \\Usage: sed [OPTION]... {script-only-if-no-other-script} [input-file]...
    \\
    \\  -n, --quiet, --silent    suppress automatic printing of pattern space
    \\  -e script, --expression=script
    \\                           add the script to the commands to be executed
    \\  -f script-file, --file=script-file
    \\                           add the contents of script-file to the commands
    \\  -i[SUFFIX], --in-place[=SUFFIX]
    \\                           edit files in place (makes backup if SUFFIX supplied)
    \\  -l N, --line-length=N    the desired line-wrap length for the `l' command
    \\  -E, -r, --regexp-extended
    \\                           use extended regular expressions in the script
    \\  -s, --separate           consider files as separate, not one long stream
    \\  -z, --null-data          separate lines by NUL characters
    \\  -u, -b, --posix          accepted
    \\  --sandbox                disable the e, r and w commands
    \\  --help                   display this help and exit
    \\  --version                output version information and exit
    \\
;

/// `-i[SUFFIX]` and `--in-place[=SUFFIX]` take an optional argument,
/// which opts.Parser has no word for: they are taken out of the command
/// line here (skipping the arguments of -e, -f and -l, which may look
/// like options), and the rest goes to the parser.
const Split = struct {
    args: []const []const u8,
    in_place: bool = false,
    suffix: []const u8 = "",
};

fn splitInPlace(arena: std.mem.Allocator, args: []const []const u8) !Split {
    var out: std.ArrayList([]const u8) = .empty;
    var s: Split = .{ .args = &.{} };
    var i: usize = 0;
    var ends = false;
    while (i < args.len) : (i += 1) {
        const a = args[i];
        if (ends or a.len < 2 or a[0] != '-') {
            try out.append(arena, a);
            continue;
        }
        if (std.mem.eql(u8, a, "--")) {
            ends = true;
            try out.append(arena, a);
            continue;
        }
        if (a[1] == '-') {
            const eq = std.mem.indexOfScalar(u8, a, '=');
            const name = a[2 .. eq orelse a.len];
            if (name.len >= 1 and std.mem.startsWith(u8, "in-place", name)) {
                s.in_place = true;
                s.suffix = if (eq) |q| a[q + 1 ..] else "";
                continue;
            }
            try out.append(arena, a);
            if (eq == null and name.len >= 1) {
                for ([_][]const u8{ "expression", "file", "line-length" }) |l| {
                    if (std.mem.startsWith(u8, l, name) and i + 1 < args.len) {
                        i += 1;
                        try out.append(arena, args[i]);
                        break;
                    }
                }
            }
            continue;
        }
        // a cluster of short options
        var keep: std.ArrayList(u8) = .empty;
        try keep.append(arena, '-');
        var j: usize = 1;
        var takes_next = false;
        while (j < a.len) : (j += 1) {
            const c = a[j];
            if (c == 'i') {
                s.in_place = true;
                s.suffix = a[j + 1 ..];
                break;
            }
            try keep.append(arena, c);
            if (c == 'e' or c == 'f' or c == 'l') {
                try keep.appendSlice(arena, a[j + 1 ..]);
                takes_next = j + 1 == a.len;
                break;
            }
        }
        if (keep.items.len > 1) try out.append(arena, keep.items);
        if (takes_next and i + 1 < args.len) {
            i += 1;
            try out.append(arena, args[i]);
        }
    }
    s.args = out.items;
    return s;
}

pub fn run(ctx: *applet.Ctx, args: []const []const u8) anyerror!u8 {
    const split = try splitInPlace(ctx.arena, args);
    var p: opts.Parser = .{ .args = split.args, .shorts = "ne:f:l:Erszub", .longs = &longs, .permute = true };
    var src: std.ArrayList(u8) = .empty;
    var chunks: std.ArrayList(sed_parse.Chunk) = .empty;
    var n_expr: usize = 0;
    var cfg: sed_exec.Config = .{ .in_place = split.in_place, .suffix = split.suffix };
    var extended = false;
    var sandbox = false;
    var any_script = false;
    while (p.next(ctx.arena) catch |e| return p.report(ctx, e)) |o| {
        if (o.short == 0) {
            if (std.mem.eql(u8, o.long, "debug")) return ctx.usage("--debug is not supported", .{});
            if (std.mem.eql(u8, o.long, "follow-symlinks")) return ctx.usage("--follow-symlinks is not supported", .{});
            if (std.mem.eql(u8, o.long, "sandbox")) sandbox = true;
            if (std.mem.eql(u8, o.long, "help")) {
                try ctx.out.writeAll(usage_text);
                return 0;
            }
            if (std.mem.eql(u8, o.long, "version")) {
                try ctx.out.writeAll("sed (rzig applets), GNU sed 4.9 compatible\n");
                return 0;
            }
            continue;
        }
        switch (o.short) {
            'n' => cfg.quiet = true,
            'E', 'r' => extended = true,
            's' => cfg.separate = true,
            'z' => cfg.delim = 0,
            'u' => cfg.unbuffered = true,
            'b' => {},
            'l' => cfg.line_len = std.fmt.parseInt(u64, o.arg.?, 10) catch
                return ctx.usage("invalid line length: {s}", .{o.arg.?}),
            'e' => {
                const text = o.arg.?;
                n_expr += 1;
                if (any_script) try src.append(ctx.arena, '\n');
                try chunks.append(ctx.arena, .{ .start = src.items.len, .len = text.len, .number = n_expr });
                try src.appendSlice(ctx.arena, text);
                any_script = true;
            },
            'f' => {
                const name = o.arg.?;
                const text = ctx.readAll(name) catch |e| {
                    ctx.warn("couldn't open file {s}: {s}", .{ name, applet.errText(e) });
                    return 4;
                };
                if (any_script) try src.append(ctx.arena, '\n');
                try chunks.append(ctx.arena, .{ .start = src.items.len, .len = text.len, .file = name });
                try src.appendSlice(ctx.arena, text);
                any_script = true;
            },
            else => unreachable,
        }
    }
    var operands = p.rest();
    if (!any_script) {
        if (operands.len == 0) return ctx.usage("no script given (usage: sed [OPTION]... {{script-only-if-no-other-script}} [input-file]...)", .{});
        try chunks.append(ctx.arena, .{ .start = 0, .len = operands[0].len, .number = 1 });
        try src.appendSlice(ctx.arena, operands[0]);
        operands = operands[1..];
    }
    if (operands.len == 0) {
        if (cfg.in_place) return ctx.usage("no input files", .{});
        cfg.files = &.{"-"};
    } else cfg.files = operands;

    var parser = sed_parse.Parser.init(ctx.arena, src.items, chunks.items, .{ .extended = extended, .sandbox = sandbox, .null_data = cfg.delim == 0 });
    const prog = parser.parse() catch |e| switch (e) {
        error.BadScript => {
            ctx.warn("{s}", .{try parser.describe(ctx.arena)});
            return parser.status;
        },
        error.Unsupported => {
            ctx.warn("{s}", .{try parser.describe(ctx.arena)});
            return 2;
        },
        else => return e,
    };
    if (prog.quiet) cfg.quiet = true;
    const exec = try sed_exec.Exec.init(ctx, prog, cfg);
    return exec.run() catch |e| switch (e) {
        error.WriteFailed => {
            ctx.warn("couldn't write to the output: {s}", .{applet.errText(error.BrokenPipe)});
            return 4;
        },
        else => return e,
    };
}

test "sed's cases" {
    try @import("casetest.zig").run(@embedFile("testdata/sed.cases"), &run);
}

test "splitInPlace takes -i and its suffix out, and leaves the arguments of -e alone" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    const s = try splitInPlace(a, &.{ "-ni.bak", "-e", "-i", "-Ee", "p", "--in-place=x", "f" });
    try std.testing.expect(s.in_place);
    try std.testing.expectEqualStrings("x", s.suffix);
    try std.testing.expectEqual(@as(usize, 6), s.args.len);
    try std.testing.expectEqualStrings("-n", s.args[0]);
    try std.testing.expectEqualStrings("-i", s.args[2]);
    try std.testing.expectEqualStrings("-Ee", s.args[3]);
    const t = try splitInPlace(a, &.{ "-ie", "p", "--", "-i" });
    try std.testing.expectEqualStrings("e", t.suffix);
    try std.testing.expectEqual(@as(usize, 3), t.args.len);
}

test "-i keeps the mode of the file and leaves no temporary file" {
    if (@import("builtin").os.tag == .windows) return error.SkipZigTest;
    const testing = std.testing;
    const io = testing.io;
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    var tmp = testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    try tmp.dir.writeFile(io, .{ .sub_path = "f", .data = "1\n2\n" });
    try @import("fsmode.zig").setPermsAt(io, tmp.dir, "f", 0o640);
    var env: std.process.Environ.Map = .init(a);
    var in: std.Io.Reader = .fixed("");
    var out: std.Io.Writer.Allocating = .init(a);
    var err: std.Io.Writer.Allocating = .init(a);
    var ctx: applet.Ctx = .{ .io = io, .arena = a, .env = &env, .name = "sed", .in = &in, .out = &out.writer, .err = &err.writer, .cwd = tmp.dir };
    try testing.expectEqual(@as(u8, 0), try run(&ctx, &.{ "-i.orig", "s/2/X/", "f" }));
    const st = try tmp.dir.statFile(io, "f", .{});
    try testing.expectEqual(@as(u32, 0o640), st.permissions.toMode() & 0o777);
    const body = try tmp.dir.readFileAlloc(io, "f", a, .unlimited);
    try testing.expectEqualStrings("1\nX\n", body);
    const old = try tmp.dir.readFileAlloc(io, "f.orig", a, .unlimited);
    try testing.expectEqualStrings("1\n2\n", old);
    var n: usize = 0;
    var it = tmp.dir.iterate();
    while (try it.next(io)) |_| n += 1;
    try testing.expectEqual(@as(usize, 2), n);
}

test "Windows: -i on a read-only file edits it, keeps the attribute and the backup's" {
    if (@import("builtin").os.tag != .windows) return error.SkipZigTest;
    const testing = std.testing;
    const io = testing.io;
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    var tmp = testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    try tmp.dir.writeFile(io, .{ .sub_path = "f", .data = "1\n2\n" });
    const fsmode = @import("fsmode.zig");
    try fsmode.setPermsAt(io, tmp.dir, "f", 0o444);
    var env: std.process.Environ.Map = .init(a);
    var in: std.Io.Reader = .fixed("");
    var out: std.Io.Writer.Allocating = .init(a);
    var err: std.Io.Writer.Allocating = .init(a);
    var ctx: applet.Ctx = .{ .io = io, .arena = a, .env = &env, .name = "sed", .in = &in, .out = &out.writer, .err = &err.writer, .cwd = tmp.dir };
    try testing.expectEqual(@as(u8, 0), try run(&ctx, &.{ "-i.orig", "s/2/X/", "f" }));
    try testing.expectEqualStrings("", err.written());
    try testing.expectEqualStrings("1\nX\n", try tmp.dir.readFileAlloc(io, "f", a, .unlimited));
    try testing.expectEqualStrings("1\n2\n", try tmp.dir.readFileAlloc(io, "f.orig", a, .unlimited));
    for ([_][]const u8{ "f", "f.orig" }) |n| {
        const st = try tmp.dir.statFile(io, n, .{});
        try testing.expectEqual(@as(u32, 0o444), fsmode.modeAt(io, a, tmp.dir, n, st) & 0o777);
    }
    try testing.expectEqual(@as(u8, 0), try run(&ctx, &.{ "-i", "s/1/Y/", "f" }));
    try testing.expectEqualStrings("Y\nX\n", try tmp.dir.readFileAlloc(io, "f", a, .unlimited));
}

test "a script error is reported before any input is read and files stay as they are" {
    const testing = std.testing;
    const io = testing.io;
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(io, .{ .sub_path = "f", .data = "1\n2\n" });
    var env: std.process.Environ.Map = .init(a);
    var in: std.Io.Reader = .fixed("stdin\n");
    var out: std.Io.Writer.Allocating = .init(a);
    var err: std.Io.Writer.Allocating = .init(a);
    var ctx: applet.Ctx = .{ .io = io, .arena = a, .env = &env, .name = "sed", .in = &in, .out = &out.writer, .err = &err.writer, .cwd = tmp.dir };
    try testing.expectEqual(@as(u8, 1), try run(&ctx, &.{ "-i", "-e", "p", "-e", "s/a", "f" }));
    try testing.expectEqualStrings("sed: -e expression #2, char 3: unterminated `s' command\n", err.written());
    try testing.expectEqualStrings("", out.written());
    try testing.expectEqualStrings("1\n2\n", try tmp.dir.readFileAlloc(io, "f", a, .unlimited));
}
