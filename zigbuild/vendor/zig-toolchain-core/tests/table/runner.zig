//! The shared test table's runner: every row of every `*.zon` in a
//! directory, checked against the module's `rewrite` (README.md in this
//! directory has the format). `zig build test` runs it on tests/table.
//!
//!   table-runner <dir> [upstream|conda_forge]
//!
//! The second argument names the zig that runs the tests: rows for that
//! zig only (`.zig = .upstream` or `.conda_forge`) run with it, and are
//! skipped without it. A row's own fields are checked too: ids are
//! unique over all files, `.rule` agrees with `.in`, `.out` and
//! `.env_out`, only a `.fail` row has a `.message`, and a row that
//! expects another program's command (`.program`, `rewrite`'s `.run`) is
//! a `.rewrite` row. A row with `.target_out` also checks
//! `query_words.target` for its target and words. A row with another
//! `.entry` checks a function of `rust_words` (register M-22) instead of
//! `rewrite`, with no wrapper's policy. A row for `"any"` target runs for
//! each of `any_targets`. Prints one line per file and every failure;
//! exits 1 when a row fails or a file does not parse.
const std = @import("std");
const ztc = @import("ztc");

const Rule = enum { keep, rewrite, drop, fail };
const Zig = enum { any, upstream, conda_forge };

/// The function a row checks (README.md, `.entry`).
const Entry = enum {
    /// `rewrite`
    rewrite,
    /// `rust_words.linkWords`
    rust_link,
    /// `rust_words.libcxxWords`
    rust_cxx,
    /// `rust_words.platformWords` and `without`: every platform word
    /// removed
    rust_platform,
    /// `rust_words.platformWords`, `matches`, `archOf` and `without`: the
    /// platform words that name the row's target removed (`rustMatch`)
    rust_match,
    /// `rust_words.nativeStaticLibs`: rustc's native-static-libs note as
    /// a zig link's Libs words
    rust_native,
};

/// One row (README.md, "Format").
const Row = struct {
    id: []const u8,
    tool: ztc.Tool,
    target: []const u8,
    in: []const []const u8,
    out: []const []const u8,
    rule: Rule,
    why: []const u8,
    message: ?[]const u8 = null,
    env: ztc.Env = &.{},
    facts: ztc.Facts = .{},
    env_out: ztc.Env = &.{},
    zig: Zig = .any,
    /// the program `rewrite` gives the words to instead of zig (`.run`)
    program: ?[]const u8 = null,
    /// the target `query_words.target` gives for `.target` and `.in`:
    /// the target the wrapper gives zig (register M-21)
    target_out: ?[]const u8 = null,
    /// the function the row checks (register M-22)
    entry: Entry = .rewrite,
};

/// The targets a row for `"any"` runs for: each OS and CPU the three
/// repositories build for.
const any_targets = [_][]const u8{
    "x86_64-linux-gnu",
    "aarch64-linux-gnu",
    "x86_64-macos-none",
    "aarch64-macos-none",
    "x86_64-windows-gnu",
    "aarch64-windows-gnu",
};

pub fn main(init: std.process.Init) !u8 {
    const arena = init.arena.allocator();
    const io = init.io;
    const args = try init.minimal.args.toSlice(arena);
    if (args.len < 2 or args.len > 3) return usage();
    const zig: ?Zig = if (args.len == 3)
        std.meta.stringToEnum(Zig, args[2]) orelse return usage()
    else
        null;

    var dir = try std.Io.Dir.cwd().openDir(io, args[1], .{ .iterate = true });
    defer dir.close(io);
    var names: std.ArrayList([]const u8) = .empty;
    var it = dir.iterate();
    while (try it.next(io)) |e| {
        if (e.kind == .file and std.mem.endsWith(u8, e.name, ".zon"))
            try names.append(arena, try arena.dupe(u8, e.name));
    }
    std.mem.sort([]const u8, names.items, {}, lessThan);
    if (names.items.len == 0) {
        std.debug.print("table-runner: no .zon file in {s}\n", .{args[1]});
        return 1;
    }

    var ids: std.StringHashMapUnmanaged([]const u8) = .empty;
    var failed: usize = 0;
    for (names.items) |name| {
        const src = try dir.readFileAllocOptions(io, name, arena, .limited(1 << 24), .of(u8), 0);
        var diag: std.zon.parse.Diagnostics = undefined;
        const rows = std.zon.parse.fromSlice([]const Row, .{
            .gpa = init.gpa,
            .arena = arena,
            .source = src,
            .diagnostics = &diag,
        }) catch |err| switch (err) {
            error.OutOfMemory => return err,
            error.ParseZon => {
                std.debug.print("{f}\n", .{diag.fmt(name)});
                failed += 1;
                continue;
            },
        };
        var ok: usize = 0;
        var skipped: usize = 0;
        var bad: usize = 0;
        for (rows) |row| {
            const prev = try ids.fetchPut(arena, row.id, name);
            if (prev) |p| {
                std.debug.print("{s}: {s}: id also in {s}\n", .{ name, row.id, p.value });
                bad += 1;
                continue;
            }
            if (fieldError(row)) |msg| {
                std.debug.print("{s}: {s}: {s}\n", .{ name, row.id, msg });
                bad += 1;
                continue;
            }
            if (row.zig != .any and row.zig != zig) {
                skipped += 1;
                continue;
            }
            const targets: []const []const u8 = if (std.mem.eql(u8, row.target, "any")) &any_targets else &.{row.target};
            var row_ok = true;
            for (targets) |t| {
                if (!try check(init.gpa, name, row, t)) row_ok = false;
            }
            if (row_ok) ok += 1 else bad += 1;
        }
        std.debug.print("{s}: {d} rows, {d} ok, {d} failed, {d} skipped\n", .{ name, rows.len, ok, bad, skipped });
        failed += bad;
    }
    return if (failed == 0) 0 else 1;
}

fn usage() u8 {
    std.debug.print("usage: table-runner <dir> [upstream|conda_forge]\n", .{});
    return 2;
}

fn lessThan(_: void, a: []const u8, b: []const u8) bool {
    return std.mem.order(u8, a, b) == .lt;
}

/// What is wrong with `row`'s own fields, or null.
fn fieldError(row: Row) ?[]const u8 {
    if (row.id.len == 0) return "empty .id";
    if (row.why.len == 0) return "empty .why";
    if (!std.mem.eql(u8, row.target, "any") and std.mem.indexOfScalar(u8, row.target, '-') == null)
        return ".target is neither a triple nor \"any\"";
    if ((row.rule == .fail) != (row.message != null)) return ".message is for .fail rows, and each needs one";
    if (row.program != null and row.rule != .rewrite) return "a row with .program is a .rewrite row";
    if (row.target_out != null and std.mem.eql(u8, row.target, "any")) return "a row with .target_out names its .target";
    if (row.entry != .rewrite and (row.tool != .cc or row.env.len != 0 or row.env_out.len != 0 or row.program != null or row.target_out != null or row.facts.debug_inputs != null or row.facts.emscripten != null))
        return "a row with another .entry has .tool .cc and no .env, .facts, .env_out, .program or .target_out";
    if (row.entry != .rewrite and row.rule == .fail) return "a row with another .entry is no .fail row: rust_words has no error";
    if (row.entry == .rust_match and std.mem.eql(u8, row.target, "any")) return "a .rust_match row names its .target";
    const changes = !eqlWords(row.in, row.out) or row.env_out.len != 0 or row.program != null;
    return switch (row.rule) {
        .fail => if (row.out.len != 0 or row.env_out.len != 0) ".fail row with words in .out or .env_out" else null,
        .keep => if (changes) ".keep row whose .out is not its .in, or with an .env_out" else null,
        .rewrite, .drop => if (!changes) "a .rewrite or .drop row whose .out is its .in and with no .env_out" else null,
    };
}

/// Whether `rewrite` gives `row`'s expectation for `target`; prints the
/// difference when it does not.
fn check(gpa: std.mem.Allocator, file: []const u8, row: Row, target: []const u8) !bool {
    if (row.target_out) |want| {
        const got = ztc.query_words.target(target, row.in);
        if (!std.mem.eql(u8, want, got)) {
            std.debug.print("{s}: {s} ({s}): expected the target [{s}], got [{s}]\n", .{ file, row.id, target, want, got });
            return false;
        }
    }
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    if (row.entry != .rewrite) return checkRust(arena_state.allocator(), file, row, target);
    const r = try ztc.rewrite(arena_state.allocator(), row.tool, target, row.env, row.facts, row.in);
    switch (r) {
        .run => |run| {
            if (row.program != null and std.mem.eql(u8, row.program.?, run.program) and eqlWords(row.out, run.words) and eqlEnv(row.env_out, run.env)) return true;
            std.debug.print("{s}: {s} ({s}): expected:", .{ file, row.id, target });
            if (row.program) |p| std.debug.print(" {s}", .{p}) else std.debug.print(" zig", .{});
            printWords(row.out);
            printEnv(row.env_out);
            std.debug.print("\n  got:      {s}", .{run.program});
            printWords(run.words);
            printEnv(run.env);
            std.debug.print("\n", .{});
            return false;
        },
        .out => |out| {
            if (row.program == null and row.rule != .fail and eqlWords(row.out, out.words) and eqlEnv(row.env_out, out.env)) return true;
            std.debug.print("{s}: {s} ({s}): ", .{ file, row.id, target });
            if (row.rule == .fail) {
                std.debug.print("expected an error with \"{s}\", got:", .{row.message.?});
            } else {
                std.debug.print("expected:", .{});
                printWords(row.out);
                printEnv(row.env_out);
                std.debug.print("\n  got:     ", .{});
            }
            printWords(out.words);
            printEnv(out.env);
            std.debug.print("\n", .{});
            return false;
        },
        .fail => |msg| {
            if (row.rule == .fail and std.mem.indexOf(u8, msg, row.message.?) != null) return true;
            std.debug.print("{s}: {s} ({s}): unexpected error: {s}\n", .{ file, row.id, target, msg });
            return false;
        },
    }
}

/// Whether `row`'s `rust_words` function gives its expectation for
/// `target`; prints the difference when it does not.
fn checkRust(a: std.mem.Allocator, file: []const u8, row: Row, target: []const u8) !bool {
    const rw = ztc.rust_words;
    const got: []const []const u8 = switch (row.entry) {
        .rewrite => unreachable,
        .rust_link => try rw.linkWords(a, target, row.in),
        .rust_cxx => try rw.libcxxWords(a, row.in),
        .rust_native => try rw.nativeStaticLibs(a, target, row.in),
        .rust_platform => try rw.without(a, row.in, try rw.platformWords(a, row.in)),
        .rust_match => try rustMatch(a, target, row.in) orelse {
            std.debug.print("{s}: {s} ({s}): no zig CPU arch in the target\n", .{ file, row.id, target });
            return false;
        },
    };
    if (eqlWords(row.out, got)) return true;
    std.debug.print("{s}: {s} ({s}): expected:", .{ file, row.id, target });
    printWords(row.out);
    std.debug.print("\n  got:     ", .{});
    printWords(got);
    std.debug.print("\n", .{});
    return false;
}

/// `in` without its platform words that name `target`'s OS and arch: a
/// target word whose triple `matches` them, an -arch whose `archOf` is
/// the arch; every other word kept. null: no zig CPU arch in `target`.
/// What to do with the words that stay is each wrapper's policy, tested
/// in its own repository.
fn rustMatch(a: std.mem.Allocator, target: []const u8, in: []const []const u8) !?[]const []const u8 {
    const rw = ztc.rust_words;
    const os = ztc.link_rules.osOf(target);
    const cpu = target[0 .. std.mem.indexOfScalar(u8, target, '-') orelse target.len];
    const arch = std.meta.stringToEnum(std.Target.Cpu.Arch, cpu) orelse return null;
    var drop: std.ArrayList(rw.PlatformWord) = .empty;
    for (try rw.platformWords(a, in)) |p| {
        const named = switch (p.what) {
            .target => rw.matches(p.triple, os, arch),
            .arch => rw.archOf(p.value) == arch,
        };
        if (named) try drop.append(a, p);
    }
    return try rw.without(a, in, drop.items);
}

fn eqlWords(a: []const []const u8, b: []const []const u8) bool {
    if (a.len != b.len) return false;
    for (a, b) |x, y| if (!std.mem.eql(u8, x, y)) return false;
    return true;
}

fn eqlEnv(a: ztc.Env, b: ztc.Env) bool {
    if (a.len != b.len) return false;
    for (a, b) |x, y| if (!std.mem.eql(u8, x[0], y[0]) or !std.mem.eql(u8, x[1], y[1])) return false;
    return true;
}

fn printWords(words: []const []const u8) void {
    for (words) |w| std.debug.print(" [{s}]", .{w});
}

fn printEnv(env: ztc.Env) void {
    for (env) |e| std.debug.print(" {s}=[{s}]", .{ e[0], e[1] });
}
