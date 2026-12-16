//! The patch applet's fixture set (patch-fixtures.txt) run against a
//! program: rzig under the name `patch`, or GNU patch, which the
//! expected results come from. test.sh runs it with rzig (G7):
//!
//!   zig run patch_fixtures.zig -- <program> <fixtures> <work dir> [--update <out>]
//!
//! Each case is a tree (`before`), a patch and a command line; the
//! program runs in the tree as `patch` (argv[0]), with the patch on its
//! stdin (`input stdin`) or at ../patch (`input file`, the args name it),
//! LC_ALL=C and nothing else in its environment. Its exit status, the
//! tree after it (every file, and every empty directory as `<path>/`),
//! its stdout and its stderr (unless `-- stderr ignore`) must equal the
//! case's expected sections. --update writes the fixtures again with the
//! expected sections taken from this run: how they were made, with GNU
//! patch 2.8 on linux.
//!
//! The file format: `== case <name>`, then `args <words>` (split at
//! spaces) and `input stdin|file`, then sections `-- before <path>`,
//! `-- patch`, `-- status <n>`, `-- after <path>`, `-- stdout`,
//! `-- stderr [ignore]`. A file section takes flags after its path:
//! `crlf` (every line ends in CR LF), `noeol` (the last line has no
//! line end) and `mixed` (a line that ends in `^M` ends in CR LF there).
//! A content line that starts with `\`, `-- ` or `== ` has one more `\`
//! in front of it. A blank line ends each case; lines starting with `#`
//! before a case's first section are comments.
const std = @import("std");
const mem = std.mem;
const Io = std.Io;

const File = struct { path: []const u8, data: []const u8 };

const Case = struct {
    name: []const u8,
    args: []const []const u8 = &.{},
    stdin: bool = true,
    /// the case's text up to its first expected section, kept by --update
    head: []const u8 = "",
    before: []const File = &.{},
    patch: []const u8 = "",
    status: ?u8 = null,
    after: []const File = &.{},
    stdout: []const u8 = "",
    stderr: []const u8 = "",
    stderr_ignore: bool = false,
};

pub fn main(init: std.process.Init) !u8 {
    const arena = init.arena.allocator();
    const io = init.io;
    const args = try init.minimal.args.toSlice(arena);
    if (args.len != 4 and !(args.len == 6 and mem.eql(u8, args[4], "--update"))) {
        std.debug.print("usage: patch_fixtures <program> <fixtures> <work dir> [--update <out>]\n", .{});
        return 2;
    }
    const cwd = Io.Dir.cwd();
    const text = try cwd.readFileAlloc(io, args[2], arena, .limited(1 << 24));
    const cases = try parse(arena, text);
    const program = try cwd.openFile(io, args[1], .{});
    defer program.close(io);
    var work = try cwd.openDir(io, args[3], .{});
    defer work.close(io);

    var failed: usize = 0;
    var out: std.ArrayList(u8) = .empty;
    if (args.len == 6) try out.appendSlice(arena, preamble(text));
    for (cases) |c| {
        const got = try runCase(arena, io, program, work, c);
        if (args.len == 6) {
            try writeCase(arena, &out, c, got);
            continue;
        }
        const diffs = try compare(arena, c, got);
        if (diffs.len == 0) {
            std.debug.print("ok   {s}\n", .{c.name});
        } else {
            failed += 1;
            std.debug.print("FAIL {s}\n{s}", .{ c.name, diffs });
        }
    }
    if (args.len == 6) {
        try cwd.writeFile(io, .{ .sub_path = args[5], .data = out.items });
        std.debug.print("patch_fixtures: wrote {d} cases to {s}\n", .{ cases.len, args[5] });
        return 0;
    }
    std.debug.print("patch_fixtures: {d} of {d} cases as expected\n", .{ cases.len - failed, cases.len });
    return if (failed == 0) 0 else 1;
}

const Result = struct {
    status: u8,
    after: []const File,
    stdout: []const u8,
    stderr: []const u8,
};

fn runCase(arena: mem.Allocator, io: Io, program: Io.File, work: Io.Dir, c: Case) !Result {
    work.deleteTree(io, c.name) catch {};
    try work.createDirPath(io, try std.fmt.allocPrint(arena, "{s}/work", .{c.name}));
    var dir = try work.openDir(io, c.name, .{});
    defer dir.close(io);
    var tree = try dir.openDir(io, "work", .{ .iterate = true });
    defer tree.close(io);
    for (c.before) |f| {
        if (f.path[f.path.len - 1] == '/') {
            try tree.createDirPath(io, f.path);
            continue;
        }
        if (std.fs.path.dirname(f.path)) |d| try tree.createDirPath(io, d);
        try tree.writeFile(io, .{ .sub_path = f.path, .data = f.data });
    }
    try dir.writeFile(io, .{ .sub_path = "patch", .data = c.patch });
    const stdin = if (c.stdin) try dir.openFile(io, "patch", .{}) else null;
    defer if (stdin) |f| f.close(io);
    const stdout = try dir.createFile(io, "stdout", .{ .read = true });
    defer stdout.close(io);
    const stderr = try dir.createFile(io, "stderr", .{ .read = true });
    defer stderr.close(io);

    var env: std.process.Environ.Map = .init(arena);
    try env.put("LC_ALL", "C");
    const argv = try mem.concat(arena, []const u8, &.{ &.{"patch"}, c.args });
    var child = try std.process.spawn(io, .{
        .exe = .{ .file = program },
        .argv = argv,
        .cwd = .{ .dir = tree },
        .environ_map = &env,
        .stdin = if (stdin) |f| .{ .file = f } else .ignore,
        .stdout = .{ .file = stdout },
        .stderr = .{ .file = stderr },
    });
    const term = try child.wait(io);
    const status: u8 = switch (term) {
        .exited => |code| code,
        else => 255,
    };

    var after: std.ArrayList(File) = .empty;
    var walker = try tree.walk(arena);
    defer walker.deinit();
    while (try walker.next(io)) |e| {
        switch (e.kind) {
            .file => try after.append(arena, .{
                .path = try arena.dupe(u8, e.path),
                .data = try e.dir.readFileAlloc(io, e.basename, arena, .limited(1 << 24)),
            }),
            .directory => {
                var sub = try e.dir.openDir(io, e.basename, .{ .iterate = true });
                defer sub.close(io);
                var it = sub.iterate();
                if (try it.next(io) == null) try after.append(arena, .{ .path = try std.fmt.allocPrint(arena, "{s}/", .{e.path}), .data = "" });
            },
            else => {},
        }
    }
    mem.sort(File, after.items, {}, struct {
        fn lt(_: void, a: File, b: File) bool {
            return mem.lessThan(u8, a.path, b.path);
        }
    }.lt);
    return .{
        .status = status,
        .after = after.items,
        .stdout = try dir.readFileAlloc(io, "stdout", arena, .limited(1 << 24)),
        .stderr = try dir.readFileAlloc(io, "stderr", arena, .limited(1 << 24)),
    };
}

fn compare(arena: mem.Allocator, c: Case, got: Result) ![]const u8 {
    var d: std.ArrayList(u8) = .empty;
    const w = struct {
        fn line(a: mem.Allocator, list: *std.ArrayList(u8), comptime fmt: []const u8, args: anytype) !void {
            try list.appendSlice(a, try std.fmt.allocPrint(a, "  " ++ fmt ++ "\n", args));
        }
    };
    if (c.status) |s| if (s != got.status) try w.line(arena, &d, "exit status {d}, expected {d}", .{ got.status, s });
    for (c.after) |want| {
        const have = for (got.after) |g| {
            if (mem.eql(u8, g.path, want.path)) break g;
        } else null;
        if (have) |h| {
            if (!mem.eql(u8, h.data, want.data)) try w.line(arena, &d, "{s} differs:\n{s}  expected:\n{s}", .{ want.path, try indent(arena, h.data), try indent(arena, want.data) });
        } else try w.line(arena, &d, "{s} is missing", .{want.path});
    }
    for (got.after) |g| {
        for (c.after) |want| {
            if (mem.eql(u8, g.path, want.path)) break;
        } else try w.line(arena, &d, "{s} is there, not expected", .{g.path});
    }
    if (!mem.eql(u8, got.stdout, c.stdout)) try w.line(arena, &d, "stdout:\n{s}  expected:\n{s}", .{ try indent(arena, got.stdout), try indent(arena, c.stdout) });
    if (!c.stderr_ignore and !mem.eql(u8, got.stderr, c.stderr)) try w.line(arena, &d, "stderr:\n{s}  expected:\n{s}", .{ try indent(arena, got.stderr), try indent(arena, c.stderr) });
    return d.items;
}

fn indent(arena: mem.Allocator, s: []const u8) ![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    var it = mem.splitScalar(u8, s, '\n');
    while (it.next()) |l| {
        if (it.index == null and l.len == 0) break;
        try out.appendSlice(arena, "    | ");
        for (l) |ch| if (ch == '\r') try out.appendSlice(arena, "^M") else try out.append(arena, ch);
        try out.append(arena, '\n');
    }
    return out.items;
}

/// The text before the first case: the file's own comments.
fn preamble(text: []const u8) []const u8 {
    if (mem.startsWith(u8, text, "== case ")) return "";
    const at = mem.indexOf(u8, text, "\n== case ") orelse return text;
    return text[0 .. at + 1];
}

fn writeCase(arena: mem.Allocator, out: *std.ArrayList(u8), c: Case, got: Result) !void {
    try out.appendSlice(arena, mem.trimEnd(u8, c.head, "\n"));
    try out.append(arena, '\n');
    try out.appendSlice(arena, try std.fmt.allocPrint(arena, "-- status {d}\n", .{got.status}));
    for (got.after) |f| try section(arena, out, "after", f.path, f.data);
    try section(arena, out, "stdout", null, got.stdout);
    if (c.stderr_ignore) {
        try out.appendSlice(arena, "-- stderr ignore\n");
    } else try section(arena, out, "stderr", null, got.stderr);
    try out.append(arena, '\n');
}

/// `-- <kind> [path] [flags]` and `data`'s lines, encoded as the header
/// says.
fn section(arena: mem.Allocator, out: *std.ArrayList(u8), kind: []const u8, path: ?[]const u8, data: []const u8) !void {
    try out.appendSlice(arena, "-- ");
    try out.appendSlice(arena, kind);
    if (path) |p| {
        try out.append(arena, ' ');
        try out.appendSlice(arena, p);
    }
    var lines: std.ArrayList([]const u8) = .empty;
    var it = mem.splitScalar(u8, data, '\n');
    while (it.next()) |l| try lines.append(arena, l);
    const noeol = lines.items[lines.items.len - 1].len != 0;
    if (!noeol) _ = lines.pop();
    var cr: usize = 0;
    for (lines.items, 0..) |l, i| {
        if (noeol and i == lines.items.len - 1) continue;
        if (mem.endsWith(u8, l, "\r")) cr += 1;
    }
    const terminated = if (noeol) lines.items.len - 1 else lines.items.len;
    const crlf = terminated > 0 and cr == terminated;
    const mixed = cr > 0 and cr < terminated;
    if (crlf) try out.appendSlice(arena, " crlf");
    if (mixed) try out.appendSlice(arena, " mixed");
    if (noeol) try out.appendSlice(arena, " noeol");
    try out.append(arena, '\n');
    for (lines.items, 0..) |l, i| {
        var body = l;
        const last_open = noeol and i == lines.items.len - 1;
        if ((crlf or mixed) and !last_open and mem.endsWith(u8, body, "\r")) body = body[0 .. body.len - 1];
        if (mem.startsWith(u8, body, "\\") or mem.startsWith(u8, body, "-- ") or mem.startsWith(u8, body, "== ")) try out.append(arena, '\\');
        try out.appendSlice(arena, body);
        if (mixed and !last_open and mem.endsWith(u8, l, "\r")) try out.appendSlice(arena, "^M");
        try out.append(arena, '\n');
    }
}

const Flags = struct { crlf: bool = false, noeol: bool = false, mixed: bool = false };

fn parse(arena: mem.Allocator, text: []const u8) ![]const Case {
    var cases: std.ArrayList(Case) = .empty;
    var lines = mem.splitScalar(u8, text, '\n');
    var cur: ?Case = null;
    var before: std.ArrayList(File) = .empty;
    var after: std.ArrayList(File) = .empty;
    var head_start: usize = 0;
    var in_head = false;
    // the open section: where its content goes
    const Target = enum { none, before, patch, after, stdout, stderr };
    var target: Target = .none;
    var path: []const u8 = "";
    var flags: Flags = .{};
    var content: std.ArrayList([]const u8) = .empty;
    var line_start: usize = 0;
    while (lines.next()) |line| {
        const this_start = line_start;
        line_start = lines.index orelse text.len;
        const is_case = mem.startsWith(u8, line, "== case ");
        const is_section = mem.startsWith(u8, line, "-- ");
        if (is_case or is_section or lines.index == null) {
            // close the open section; the blank line before the next
            // case (or the end) is not content
            if ((is_case or lines.index == null) and content.items.len > 0 and content.items[content.items.len - 1].len == 0) _ = content.pop();
            if (cur) |*c| {
                const data = try encode(arena, content.items, flags);
                switch (target) {
                    .none => {},
                    .before => try before.append(arena, .{ .path = path, .data = data }),
                    .patch => c.patch = data,
                    .after => try after.append(arena, .{ .path = path, .data = data }),
                    .stdout => c.stdout = data,
                    .stderr => c.stderr = data,
                }
            }
            content.clearRetainingCapacity();
            target = .none;
        }
        if (is_case or lines.index == null) {
            if (cur) |*c| {
                if (in_head) c.head = text[head_start..this_start];
                c.before = try before.toOwnedSlice(arena);
                c.after = try after.toOwnedSlice(arena);
                try cases.append(arena, c.*);
            }
            cur = null;
            if (!is_case) break;
            cur = .{ .name = line["== case ".len..] };
            head_start = this_start;
            in_head = true;
            continue;
        }
        const c = if (cur) |*p| p else continue;
        if (is_section) {
            var words = mem.tokenizeScalar(u8, line[3..], ' ');
            const kind = words.next() orelse return error.BadFixture;
            flags = .{};
            path = "";
            if (mem.eql(u8, kind, "status")) {
                if (in_head) c.head = text[head_start..this_start];
                in_head = false;
                c.status = try std.fmt.parseInt(u8, words.next() orelse return error.BadFixture, 10);
                continue;
            }
            target = std.meta.stringToEnum(Target, kind) orelse return error.BadFixture;
            if (target == .after or target == .stdout or target == .stderr) {
                if (in_head) c.head = text[head_start..this_start];
                in_head = false;
            }
            if (target == .before or target == .after) path = words.next() orelse return error.BadFixture;
            while (words.next()) |f| {
                if (mem.eql(u8, f, "crlf")) flags.crlf = true else if (mem.eql(u8, f, "noeol")) flags.noeol = true else if (mem.eql(u8, f, "mixed")) flags.mixed = true else if (mem.eql(u8, f, "ignore") and target == .stderr) c.stderr_ignore = true else return error.BadFixture;
            }
            continue;
        }
        if (target == .none) {
            if (mem.startsWith(u8, line, "args")) {
                var list: std.ArrayList([]const u8) = .empty;
                var words = mem.tokenizeScalar(u8, line[4..], ' ');
                while (words.next()) |word| try list.append(arena, word);
                c.args = list.items;
            } else if (mem.eql(u8, line, "input stdin")) {
                c.stdin = true;
            } else if (mem.eql(u8, line, "input file")) {
                c.stdin = false;
            } else if (line.len != 0 and line[0] != '#') return error.BadFixture;
            continue;
        }
        try content.append(arena, if (mem.startsWith(u8, line, "\\")) line[1..] else line);
    }
    return cases.items;
}

/// A section's lines as file bytes (see the file format above).
fn encode(arena: mem.Allocator, lines: []const []const u8, flags: Flags) ![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    const n = lines.len;
    for (lines, 0..) |l, i| {
        var body = l;
        var cr = flags.crlf;
        if (flags.mixed and mem.endsWith(u8, body, "^M")) {
            body = body[0 .. body.len - 2];
            cr = true;
        }
        try out.appendSlice(arena, body);
        if (flags.noeol and i == n - 1) break;
        if (cr) try out.append(arena, '\r');
        try out.append(arena, '\n');
    }
    return out.items;
}
