//! awk (and gawk, the same applet): POSIX.1-2024 awk with what gawk
//! accepts that scripts and Makefiles use.
//!
//!     awk [-F fs] [-v name=value]... [-f progfile]... [--] ['program'] [operand]...
//!
//! Options: -F fs (FS; a string's escapes are undone, "" is one field
//! per byte), -v name=value (before BEGIN; escapes undone; a value that
//! looks like a number is a numeric string), -e program-text (--source; several,
//! mixed with -f in order; the first operand is then a data file), -f progfile (several; "-" is
//! standard input; with -f the first operand is a data file, not the
//! program), -V and --version (a line naming this awk), the long forms
//! --field-separator --assign --file, and -- . Every other option,
//! gawk's --posix --lint --re-interval ... included, is exit status 2.
//! Operands are files, `-` for standard input, or name=value assignments
//! made when they are reached; no file operand means standard input.
//!
//! The language is all of POSIX's: patterns (BEGIN and END several
//! times, expressions, /regex/, ranges), the statements, getline in all
//! its forms, print and printf with > >> and | redirection, user
//! functions, regular expressions (EREs with awk's escapes, dynamic
//! ones from strings), the built-in variables and functions, and these
//! gawk extensions: ** and **=, length of an array, regular expression
//! RS, FS="" for one field per byte, hex and octal constants in program
//! text, strtonum, and or xor lshift rshift compl, match's third argument
//! (the groups and their places), asort and asorti (two arguments), isarray,
//! typeof, gensub (the
//! three- and four-argument forms), systime, strftime and mktime (the
//! local zone is TZ's, as date's), nextfile, delete of a whole array, \y
//! in regular expressions, printf's %a and %N$, and /dev/stdout
//! /dev/stderr /dev/stdin. Whatever else is gawk's is a syntax error that
//! says so, never a silent no-op: the function patsplit,
//! split's fourth argument, close's
//! second, asort's rule argument, the variables IGNORECASE FPAT FIELDWIDTHS RT PROCINFO ERRNO,
//! BEGINFILE and ENDFILE, `switch`, `|&`, @include. Commands run through `sh -c`. A syntax error is status
//! 2 and names the line (gawk's is 1); a fatal run-time error, division by
//! zero included, is status 2. Bytes, not characters. A command's standard
//! error is passed on to the context's.
//!
//! The sources: awk_lex.zig, awk_parse.zig (the tree), awk_re.zig (regular
//! expressions), awk_val.zig (values), awk_fmt.zig (printf), awk_io.zig
//! (records and commands), awk_run.zig (the interpreter).
const std = @import("std");
const applet = @import("applet.zig");
const opts = @import("opts.zig");
const parse = @import("awk_parse.zig");
const val = @import("awk_val.zig");
const run_mod = @import("awk_run.zig");

const version_line = "rzig awk 1.0 (POSIX awk with gawk extensions)\n";

pub fn run(ctx: *applet.Ctx, args: []const []const u8) anyerror!u8 {
    var p: opts.Parser = .{
        .args = args,
        .shorts = "F:v:f:e:V",
        .longs = &.{
            .{ .name = "version", .short = 'V' },
            .{ .name = "file", .arg = true, .short = 'f' },
            .{ .name = "source", .arg = true, .short = 'e' },
            .{ .name = "assign", .arg = true, .short = 'v' },
            .{ .name = "field-separator", .arg = true, .short = 'F' },
        },
    };
    var fs: ?[]const u8 = null;
    var assigns: std.ArrayList([]const u8) = .empty;
    // program sources in order: a file (`f`) or text given with -e
    const Piece = struct { is_text: bool, s: []const u8 };
    var files: std.ArrayList(Piece) = .empty;
    while (p.next(ctx.arena) catch |e| return p.report(ctx, e)) |o| switch (o.short) {
        'F' => fs = o.arg.?,
        'v' => try assigns.append(ctx.arena, o.arg.?),
        'f' => try files.append(ctx.arena, .{ .is_text = false, .s = o.arg.? }),
        'e' => try files.append(ctx.arena, .{ .is_text = true, .s = o.arg.? }),
        'V' => {
            try ctx.out.writeAll(version_line);
            return 0;
        },
        else => unreachable,
    };
    var operands = p.rest();
    var src: []const u8 = undefined;
    var origin: []const u8 = "cmd. line";
    if (files.items.len == 0) {
        if (operands.len == 0) return ctx.usage("usage: awk [-F fs] [-v var=value] [-f progfile | 'program'] [file ...]", .{});
        src = operands[0];
        operands = operands[1..];
    } else {
        var text: std.ArrayList(u8) = .empty;
        for (files.items) |piece| {
            if (piece.is_text) {
                try text.appendSlice(ctx.arena, piece.s);
            } else {
                const path = if (std.mem.eql(u8, piece.s, "/dev/stdin")) "-" else piece.s;
                const data = ctx.readAll(path) catch |e| {
                    ctx.warn("fatal: cannot open source file `{s}' for reading: {s}", .{ piece.s, applet.errText(e) });
                    return 2;
                };
                try text.appendSlice(ctx.arena, data);
            }
            try text.append(ctx.arena, '\n');
        }
        src = text.items;
        if (files.items.len == 1) origin = if (files.items[0].is_text) "cmd. line" else files.items[0].s;
    }
    for (assigns.items) |a| {
        if (!run_mod.Interp.isAssignment(a)) return ctx.usage("invalid -v argument `{s}', no `=' or bad name", .{a});
    }
    const prog = parse.parse(ctx.arena, ctx, src, origin) catch |e| switch (e) {
        error.Syntax => return 2,
        else => |x| return x,
    };
    var pool: val.Pool = .init(ctx.arena);
    var it = try run_mod.Interp.init(ctx, &pool, &prog);
    it.origin = origin;
    var argv_list: std.ArrayList([]const u8) = .empty;
    try argv_list.append(ctx.arena, ctx.name);
    try argv_list.appendSlice(ctx.arena, operands);
    try it.setup(argv_list.items);
    if (fs) |f| {
        const text = try @import("awk_lex.zig").unescape(ctx.arena, f, ctx, "cmd. line", 0);
        try it.setGlobalStr(parse.V.FS, text);
    }
    for (assigns.items) |a| it.assignText(a) catch |e| switch (e) {
        error.Fatal => return 2,
        else => |x| return x,
    };
    return it.runProgram();
}

/// What `sh -c` runs in the awk cases: on unix the host's own sh and tools (the
/// cases were recorded with them); Windows has none, so the table's sh and applets.
const case_table: []const applet.Entry = if (@import("builtin").os.tag == .windows) &@import("sh_testtab.zig").table else &.{};

test "awk's cases" {
    try @import("casetest.zig").runTable(@embedFile("testdata/awk.cases"), &run, case_table);
}

test "awk's hand-written cases" {
    // what the reference tool cannot give: this awk's own words and statuses
    try @import("casetest.zig").run(@embedFile("testdata/awk_hand.cases"), &run);
}

/// A stand-in for the table's `sh`: `sh -c cmd` where cmd is one of a few
/// words, so commands can be tested in process, on the context's streams.
fn fakeSh(ctx: *applet.Ctx, args: []const []const u8) anyerror!u8 {
    if (args.len != 2 or !std.mem.eql(u8, args[0], "-c")) return 2;
    const cmd = args[1];
    if (std.mem.eql(u8, cmd, "hello")) {
        try ctx.out.writeAll("hello\nworld\n");
        return 0;
    }
    if (std.mem.eql(u8, cmd, "upper")) {
        const data = try ctx.in.allocRemaining(ctx.arena, .unlimited);
        for (data) |c| try ctx.out.writeByte(std.ascii.toUpper(c));
        return 0;
    }
    if (std.mem.eql(u8, cmd, "fail")) return 3;
    return 127;
}

test "commands run in process when the table has an sh" {
    const table = [_]applet.Entry{.{ .name = "sh", .run = &fakeSh }};
    try @import("casetest.zig").runTable(@embedFile("testdata/awk_sh.cases"), &run, &table);
}

test {
    _ = @import("awk_parse.zig");
    _ = @import("awk_run.zig");
    _ = @import("awk_val.zig");
    _ = @import("awk_fmt.zig");
    _ = @import("awk_lex.zig");
    _ = @import("awk_re.zig");
    _ = @import("awk_io.zig");
}
