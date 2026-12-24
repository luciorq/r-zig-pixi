//! The applets' fixture runner. A case file says, per case, the command
//! line, the files and stdin before the run, and what the run must give:
//! stdout, the exit status, whether stderr has text, files afterwards. The
//! expectations are what the reference tool gave for the same input
//! (recorded once, on the build host: GNU sed, grep and awk, the host's
//! coreutils or busybox; the first line of the file names it), so a case
//! holds the applet to that tool's behaviour.
//!
//!     test "cat's cases" { try casetest.run(@embedFile("testdata/cat.cases"), &cat.run); }
//!
//! The format, one directive a line:
//!
//!     # a comment (between cases)
//!     == the case's title
//!     $ cat -n a.txt -        the command: words; '...' and "..." quote, \ escapes
//!     % NAME=value            an environment variable for the run
//!     < text                  a line of stdin
//!     @ path                  a file made before the run (its parents too); its lines follow
//!     | text                  a line of the file named last
//!     @x path                 the same, executable
//!     @d path                 a directory
//!     @l path -> target       a symbolic link
//!     > text                  a line of the expected stdout
//!     ? 1                     the expected exit status (0 when absent)
//!     ?= 2                    (in a .in file) the status is r-zig's own rule, not the
//!                             reference's: an unknown option exits 2 in every applet
//!     !                       stderr must have text (it must be empty when absent)
//!     !~ text                 stderr must contain this text
//!     = path                  a file's expected content after the run; its lines follow with |
//!     =- path                 the path must not exist after the run
//!     ~ WHERE -- reason       the case runs only where WHERE holds (else it is skipped and
//!                             counted); the reason is required. WHERE is one of: unix (not
//!                             windows), linux, macos, windows, not macos, not windows,
//!                             case-sensitive (a file system that tells "a" from "A": linux)
//!
//! On Windows no `@l` link is made (creating one needs a privilege most
//! users lack): a case whose command, stdin, output or files name one is
//! skipped (and counted), the others run without it. A case whose
//! fixture file has a name Windows does not allow (std answers
//! BadPathName) is skipped too.
//!
//! In a content line (<, |, >): \\ is a backslash, \t a tab, \r a carriage
//! return, \0 a NUL, \xHH a byte; a line that ends in \c has no newline;
//! `x\*N;` is the byte x (plain or one of the escapes) N times in all, N from
//! 2 on, so that a megabyte of one byte is a few characters of the file
//! (the generator writes it for a run of 100 or more).
//! The command runs in an empty temporary directory, `ctx.cwd`.
const std = @import("std");
const mem = std.mem;
const Io = std.Io;
const Allocator = mem.Allocator;
const applet = @import("applet.zig");

const File = struct { path: []const u8, kind: enum { file, exe, dir, link } = .file, data: std.ArrayList(u8) = .empty, target: []const u8 = "" };
const After = struct { path: []const u8, absent: bool = false, data: std.ArrayList(u8) = .empty };

const Case = struct {
    title: []const u8,
    line: usize,
    argv: []const []const u8 = &.{},
    env: std.ArrayList([2][]const u8) = .empty,
    stdin: std.ArrayList(u8) = .empty,
    files: std.ArrayList(File) = .empty,
    stdout: std.ArrayList(u8) = .empty,
    status: u8 = 0,
    stderr_text: bool = false,
    stderr_has: std.ArrayList([]const u8) = .empty,
    after: std.ArrayList(After) = .empty,
    /// The `~` directive's condition, when the case has one.
    only: ?[]const u8 = null,
};

/// Whether a `~` condition holds on the OS the tests run on.
fn holds(where: []const u8) ?bool {
    const os = @import("builtin").os.tag;
    if (mem.eql(u8, where, "unix")) return os != .windows;
    if (mem.eql(u8, where, "linux")) return os == .linux;
    if (mem.eql(u8, where, "macos")) return os == .macos;
    if (mem.eql(u8, where, "windows")) return os == .windows;
    if (mem.eql(u8, where, "not macos")) return os != .macos;
    if (mem.eql(u8, where, "not windows")) return os != .windows;
    if (mem.eql(u8, where, "case-sensitive")) return os != .macos and os != .windows;
    return null;
}

pub const ParseError = error{BadCaseFile} || Allocator.Error;

/// A content line's bytes: escapes undone, a newline added unless it ends in \c.
fn content(arena: Allocator, out: *std.ArrayList(u8), text: []const u8) ParseError!void {
    const start = out.items.len;
    var i: usize = 0;
    while (i < text.len) : (i += 1) {
        const c = text[i];
        if (c != '\\') {
            try out.append(arena, c);
            continue;
        }
        i += 1;
        if (i == text.len) return error.BadCaseFile;
        switch (text[i]) {
            '\\' => try out.append(arena, '\\'),
            't' => try out.append(arena, '\t'),
            'r' => try out.append(arena, '\r'),
            '0' => try out.append(arena, 0),
            'c' => {
                if (i + 1 != text.len) return error.BadCaseFile;
                return;
            },
            'x' => {
                if (i + 2 >= text.len) return error.BadCaseFile;
                try out.append(arena, std.fmt.parseInt(u8, text[i + 1 .. i + 3], 16) catch return error.BadCaseFile);
                i += 2;
            },
            // `x\*N;`: the byte before, N times in all (a megabyte of one byte in a few characters)
            '*' => {
                if (out.items.len == start) return error.BadCaseFile;
                const end = mem.indexOfScalarPos(u8, text, i + 1, ';') orelse return error.BadCaseFile;
                const n = std.fmt.parseInt(u32, text[i + 1 .. end], 10) catch return error.BadCaseFile;
                if (n < 2 or n > 1 << 28) return error.BadCaseFile;
                try out.appendNTimes(arena, out.items[out.items.len - 1], n - 1);
                i = end;
            },
            else => return error.BadCaseFile,
        }
    }
    try out.append(arena, '\n');
}

/// The words of a command line: blanks separate, '...' takes its text
/// as it is, "..." too but for \" and \\, a backslash outside quotes
/// takes the next character.
pub fn words(arena: Allocator, line: []const u8) ParseError![]const []const u8 {
    var out: std.ArrayList([]const u8) = .empty;
    var cur: std.ArrayList(u8) = .empty;
    var in_word = false;
    var i: usize = 0;
    while (i < line.len) : (i += 1) {
        const c = line[i];
        switch (c) {
            ' ', '\t' => if (in_word) {
                try out.append(arena, try cur.toOwnedSlice(arena));
                in_word = false;
            },
            '\'' => {
                in_word = true;
                const end = mem.indexOfScalarPos(u8, line, i + 1, '\'') orelse return error.BadCaseFile;
                try cur.appendSlice(arena, line[i + 1 .. end]);
                i = end;
            },
            '"' => {
                in_word = true;
                i += 1;
                while (i < line.len and line[i] != '"') : (i += 1) {
                    if (line[i] == '\\' and i + 1 < line.len and (line[i + 1] == '"' or line[i + 1] == '\\')) i += 1;
                    try cur.append(arena, line[i]);
                }
                if (i == line.len) return error.BadCaseFile;
            },
            '\\' => {
                in_word = true;
                i += 1;
                if (i == line.len) return error.BadCaseFile;
                try cur.append(arena, line[i]);
            },
            else => {
                in_word = true;
                try cur.append(arena, c);
            },
        }
    }
    if (in_word) try out.append(arena, try cur.toOwnedSlice(arena));
    return out.items;
}

fn parse(arena: Allocator, text: []const u8) ParseError![]Case {
    var cases: std.ArrayList(Case) = .empty;
    var into: ?*std.ArrayList(u8) = null;
    var n: usize = 0;
    var lines = mem.splitScalar(u8, text, '\n');
    while (lines.next()) |raw| {
        n += 1;
        const line = mem.trimEnd(u8, raw, "\r");
        if (mem.startsWith(u8, line, "== ")) {
            try cases.append(arena, .{ .title = line[3..], .line = n });
            into = null;
            continue;
        }
        if (cases.items.len == 0) {
            if (line.len == 0 or line[0] == '#') continue;
            return error.BadCaseFile;
        }
        const c = &cases.items[cases.items.len - 1];
        if (line.len == 0 or (line[0] == '#' and into == null)) continue;
        const body = if (line.len > 2) line[2..] else "";
        if (mem.startsWith(u8, line, "$ ")) {
            c.argv = try words(arena, body);
            into = null;
        } else if (mem.startsWith(u8, line, "% ")) {
            const eq = mem.indexOfScalar(u8, body, '=') orelse return error.BadCaseFile;
            try c.env.append(arena, .{ body[0..eq], body[eq + 1 ..] });
        } else if (line[0] == '<' and (line.len == 1 or line[1] == ' ')) {
            try content(arena, &c.stdin, body);
        } else if (line[0] == '>' and (line.len == 1 or line[1] == ' ')) {
            try content(arena, &c.stdout, body);
        } else if (line[0] == '|' and (line.len == 1 or line[1] == ' ')) {
            try content(arena, into orelse return error.BadCaseFile, body);
        } else if (mem.startsWith(u8, line, "@ ") or mem.startsWith(u8, line, "@x ")) {
            const exe = line[1] == 'x';
            try c.files.append(arena, .{ .path = line[if (exe) 3 else 2..], .kind = if (exe) .exe else .file });
            into = &c.files.items[c.files.items.len - 1].data;
        } else if (mem.startsWith(u8, line, "@d ")) {
            try c.files.append(arena, .{ .path = line[3..], .kind = .dir });
            into = null;
        } else if (mem.startsWith(u8, line, "@l ")) {
            const at = mem.indexOf(u8, line, " -> ") orelse return error.BadCaseFile;
            try c.files.append(arena, .{ .path = line[3..at], .kind = .link, .target = line[at + 4 ..] });
            into = null;
        } else if (mem.startsWith(u8, line, "?= ")) {
            // the generator's note that the status is r-zig's own;  follows
        } else if (mem.startsWith(u8, line, "? ")) {
            c.status = std.fmt.parseInt(u8, body, 10) catch return error.BadCaseFile;
        } else if (mem.eql(u8, line, "!")) {
            c.stderr_text = true;
        } else if (mem.startsWith(u8, line, "!~ ")) {
            c.stderr_text = true;
            try c.stderr_has.append(arena, line[3..]);
        } else if (mem.startsWith(u8, line, "~ ")) {
            const sep = mem.indexOf(u8, body, " -- ") orelse return error.BadCaseFile;
            if (holds(body[0..sep]) == null or body.len == sep + 4) return error.BadCaseFile;
            c.only = body[0..sep];
        } else if (mem.startsWith(u8, line, "=- ")) {
            try c.after.append(arena, .{ .path = line[3..], .absent = true });
            into = null;
        } else if (mem.startsWith(u8, line, "= ")) {
            try c.after.append(arena, .{ .path = body });
            into = &c.after.items[c.after.items.len - 1].data;
        } else return error.BadCaseFile;
    }
    return cases.items;
}

fn show(label: []const u8, bytes: []const u8) void {
    std.debug.print("  {s} ({d} bytes):\n", .{ label, bytes.len });
    var it = mem.splitScalar(u8, bytes, '\n');
    while (it.next()) |l| {
        if (l.len == 0 and it.peek() == null) break;
        std.debug.print("    |", .{});
        for (l) |ch| {
            if (ch >= 0x20 and ch < 0x7f and ch != '\\') std.debug.print("{c}", .{ch}) else std.debug.print("\\x{x:0>2}", .{ch});
        }
        std.debug.print("{s}\n", .{if (it.peek() == null) "\\c" else ""});
    }
}

/// Whether a case with links in its fixture uses one of them: a link's name is a substring of a
/// command word, or of the stdin, the expected stdout or a file the case looks at. (A case
/// with no links is false.)
fn namesALink(c: Case) bool {
    for (c.files.items) |f| {
        if (f.kind != .link) continue;
        const base = std.fs.path.basename(f.path);
        for (c.argv[1..]) |w| {
            if (mem.indexOf(u8, w, base) != null) return true;
            if (mem.indexOfAny(u8, w, "*?[") != null) return true; // a pattern may reach it
        }
        if (mem.indexOf(u8, c.stdout.items, base) != null or mem.indexOf(u8, c.stdin.items, base) != null) return true;
        for (c.after.items) |a| if (mem.indexOf(u8, a.path, base) != null or mem.indexOf(u8, a.data.items, base) != null) return true;
        for (c.stderr_has.items) |h| if (mem.indexOf(u8, h, base) != null) return true;
    }
    return false;
}

const FixtureError = struct { path: []const u8, err: anyerror };

/// Makes the case's files, directories and links in `dir`; the first that cannot be made, or null.
fn makeFixture(io: Io, dir: Io.Dir, files: []const File) ?FixtureError {
    for (files) |f| {
        const r: anyerror!void = blk: {
            if (std.fs.path.dirname(f.path)) |d| dir.createDirPath(io, d) catch |e| break :blk e;
            switch (f.kind) {
                .dir => dir.createDirPath(io, f.path) catch |e| break :blk e,
                .link => if (@import("builtin").os.tag != .windows) dir.symLink(io, f.target, f.path, .{}) catch |e| break :blk e,
                .file, .exe => {
                    dir.writeFile(io, .{ .sub_path = f.path, .data = f.data.items }) catch |e| break :blk e;
                    if (f.kind == .exe and @import("builtin").os.tag != .windows) {
                        const fh = dir.openFile(io, f.path, .{}) catch |e| break :blk e;
                        defer fh.close(io);
                        fh.setPermissions(io, @import("fsmode.zig").perms(0o755)) catch |e| break :blk e;
                    }
                },
            }
        };
        r catch |e| return .{ .path = f.path, .err = e };
    }
    return null;
}

/// Every case of `text` through `run_fn`; fails after the last case when
/// any case did, each one named with what differed.
pub fn run(text: []const u8, run_fn: applet.Run) !void {
    return runTable(text, run_fn, &.{});
}

/// The case files of a shell that has two names, run under the other one
/// (testdata/bash_*.cases under "sh"): the command of a case that is
/// `from` is called `to`.
threadlocal var rename: ?[2][]const u8 = null;

fn renamed(name: []const u8) []const u8 {
    if (rename) |r| if (mem.eql(u8, name, r[0])) return r[1];
    return name;
}

pub fn runTableAs(text: []const u8, run_fn: applet.Run, table: []const applet.Entry, from: []const u8, to: []const u8) !void {
    rename = .{ from, to };
    defer rename = null;
    return runTable(text, run_fn, table);
}

/// The same, for an applet that runs others: `table` is `ctx.table`.
pub fn runTable(text: []const u8, run_fn: applet.Run, table: []const applet.Entry) !void {
    const io = std.testing.io;
    // The expectations were recorded under umask 002 (files made 0664); the
    // machine's own umask (022 on macOS) must not change what a case sees.
    const old_umask = @import("fsmode.zig").setUmask(0o002);
    defer _ = @import("fsmode.zig").setUmask(old_umask);
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const cases = parse(arena, text) catch |e| {
        std.debug.print("casetest: the case file does not parse ({t})\n", .{e});
        return e;
    };
    var failed: usize = 0;
    var skipped: usize = 0;
    var failed_at: std.ArrayList(usize) = .empty; // indices of the failed cases, listed at the end
    defer if (skipped != 0) std.debug.print("casetest: {d} of {d} cases skipped on this OS (~ directive; on Windows also a case that uses a link)\n", .{ skipped, cases.len });
    for (cases, 0..) |c, ci| {
        if (c.only) |w| if (!holds(w).?) {
            skipped += 1;
            continue;
        };
        // On Windows symbolic links are never made (they need a privilege most users lack, and a
        // test must not depend on who runs it). A case whose fixture has links runs without them
        // when nothing in it names one (not the command line, not the expected output or files):
        // the links are then only bystanders. Otherwise it is skipped.
        if (@import("builtin").os.tag == .windows and namesALink(c)) {
            skipped += 1;
            continue;
        }
        if (c.argv.len == 0) {
            std.debug.print("case '{s}' (line {d}): no command line\n", .{ c.title, c.line });
            failed += 1;
            continue;
        }
        var tmp = std.testing.tmpDir(.{ .iterate = true });
        defer tmp.cleanup();
        if (makeFixture(io, tmp.dir, c.files.items)) |bad_file| {
            if (@import("builtin").os.tag == .windows and bad_file.err == error.BadPathName) {
                // a fixture file whose name Windows does not allow (: * ? < > | " a tab, a trailing dot or space)
                skipped += 1;
                continue;
            }
            std.debug.print("case '{s}' (line {d}): cannot make the fixture file '{s}' ({t})\n", .{ c.title, c.line, bad_file.path, bad_file.err });
            failed += 1;
            try failed_at.append(arena, ci);
            continue;
        }
        var env: std.process.Environ.Map = .init(arena);
        for (c.env.items) |kv| try env.put(kv[0], kv[1]);
        var in: Io.Reader = .fixed(c.stdin.items);
        var out: Io.Writer.Allocating = .init(arena);
        var err: Io.Writer.Allocating = .init(arena);
        var ctx: applet.Ctx = .{
            .io = io,
            .arena = arena,
            .env = &env,
            .name = renamed(c.argv[0]),
            .in = &in,
            .out = &out.writer,
            .err = &err.writer,
            .cwd = tmp.dir,
            .table = table,
        };
        const status: u8 = run_fn(&ctx, c.argv[1..]) catch |e| blk: {
            err.writer.print("{s}: error {t}\n", .{ c.argv[0], e }) catch {};
            break :blk 125;
        };
        var bad = false;
        const fail = struct {
            fn head(b: *bool, cs: Case) void {
                if (!b.*) std.debug.print("case '{s}' (line {d}):", .{ cs.title, cs.line });
                if (!b.*) {
                    for (cs.argv) |w| std.debug.print(" {s}", .{w});
                    std.debug.print("\n", .{});
                }
                b.* = true;
            }
        }.head;
        if (!mem.eql(u8, out.written(), c.stdout.items)) {
            fail(&bad, c);
            show("stdout expected", c.stdout.items);
            show("stdout got", out.written());
        }
        if (status != c.status) {
            fail(&bad, c);
            std.debug.print("  exit status expected {d}, got {d}\n", .{ c.status, status });
        }
        if (c.stderr_text != (err.written().len != 0)) {
            fail(&bad, c);
            std.debug.print("  stderr expected {s}\n", .{if (c.stderr_text) "to have text, and is empty" else "empty"});
        }
        for (c.stderr_has.items) |want| if (mem.indexOf(u8, err.written(), want) == null) {
            fail(&bad, c);
            std.debug.print("  stderr expected to contain: {s}\n", .{want});
        };
        for (c.after.items) |a| {
            const got: ?[]u8 = tmp.dir.readFileAlloc(io, a.path, arena, .unlimited) catch null;
            if (a.absent) {
                const there = if (tmp.dir.statFile(io, a.path, .{ .follow_symlinks = false })) |_| true else |_| false;
                if (there) {
                    fail(&bad, c);
                    std.debug.print("  {s} expected to be gone, and is there\n", .{a.path});
                }
            } else if (got == null) {
                fail(&bad, c);
                std.debug.print("  {s} expected, and cannot be read\n", .{a.path});
            } else if (!mem.eql(u8, got.?, a.data.items)) {
                fail(&bad, c);
                show(a.path, a.data.items);
                show("got", got.?);
            }
        }
        if (bad) {
            if (err.written().len != 0) show("stderr", err.written());
            failed += 1;
            try failed_at.append(arena, ci);
        }
    }
    if (failed != 0) {
        for (failed_at.items) |ci| std.debug.print("casetest: FAILED line {d}: {s}\n", .{ cases[ci].line, cases[ci].title });
        std.debug.print("casetest: {d} of {d} cases failed\n", .{ failed, cases.len });
        return error.CasesFailed;
    }
}

test "words" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const w = try words(arena_state.allocator(), "sed -e 's/a b/c/' \"x \\\" y\" a\\ b ''");
    try std.testing.expectEqual(@as(usize, 6), w.len);
    try std.testing.expectEqualStrings("s/a b/c/", w[2]);
    try std.testing.expectEqualStrings("x \" y", w[3]);
    try std.testing.expectEqualStrings("a b", w[4]);
    try std.testing.expectEqualStrings("", w[5]);
}

test "content lines: escapes and \\c" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var out: std.ArrayList(u8) = .empty;
    try content(arena, &out, "a\\tb\\\\\\x41");
    try content(arena, &out, "end\\c");
    try std.testing.expectEqualStrings("a\tb\\A\nend", out.items);
}

test "content lines: a run of one byte" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var out: std.ArrayList(u8) = .empty;
    try content(arena, &out, "ax\\*3;b\\0\\*2;\\\\\\*4;\\x41\\*2; \\*3;.");
    try std.testing.expectEqualStrings("axxxb\x00\x00\\\\\\\\AA   .\n", out.items);
    out.clearRetainingCapacity();
    try content(arena, &out, "y\\*1000000;\\c");
    try std.testing.expectEqual(@as(usize, 1000000), out.items.len);
    try std.testing.expect(mem.allEqual(u8, out.items, 'y'));
    // no byte before it in the line, no count, no end, a count of one, too many: no case file
    out.clearRetainingCapacity();
    try content(arena, &out, "first");
    inline for (.{ "\\*3;", "a\\*;", "a\\*3", "a\\*1;", "a\\*0;", "a\\*x;", "a\\*999999999;", "a\\*-3;" }) |bad| {
        try std.testing.expectError(error.BadCaseFile, content(arena, &out, bad));
    }
}
