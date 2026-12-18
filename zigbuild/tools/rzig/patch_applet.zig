//! rzig as `patch` (wave 18 G7): unified diffs applied by GNU patch
//! 2.8's rules, so a package's configure script or Makevars that runs
//! `patch -p1 < x.diff` gets GNU's result on a machine without patch(1).
//! The rules (names, -p, offset and fuzz, CR LF, reject files, messages)
//! are zigbuild/patcher/gnu.zig's; this file reads the command line, the
//! patch and the files, and writes the results.
//!
//! linux and macOS only: build.zig installs it as R_HOME/bin/toolchain/
//! rcmd/patch, a directory etc/Rcmd_environ puts first on R CMD's PATH
//! and no plain R session sees (decision D2 b: reduced tools are R CMD's
//! only). Windows keeps busybox's patch.
//!
//! Options: -p/--strip, -i/--input, -d/--directory, -N/--forward,
//! -R/--reverse, -f/--force, -t/--batch, -s/--silent/--quiet, -b/--backup,
//! -z/--suffix, --backup-if-mismatch, --no-backup-if-mismatch,
//! -r/--reject-file, -F/--fuzz, -E/--remove-empty-files,
//! -l/--ignore-whitespace, -u/--unified, --dry-run, --binary,
//! --reject-format=unified, --help, -v/--version; and the operands
//! [originalfile [patchfile]]. Any other option GNU patch has stops with
//! exit status 2 and a message naming it, as does an option GNU patch
//! does not have: nothing falls back to another patch on PATH. No
//! questions are asked: every question gets the answer GNU patch gives
//! when its stdout is not a terminal (no to "Assume -R?", "Apply
//! anyway?" and "File to patch:"). Backups are simple (`.orig`, or
//! SIMPLE_BACKUP_SUFFIX, or -z); VERSION_CONTROL=numbered stops with
//! status 2. POSIXLY_CORRECT turns off the backup on a mismatch and
//! takes the first existing name, as in GNU patch.
const std = @import("std");
const builtin = @import("builtin");
const mem = std.mem;
const Io = std.Io;
const Allocator = mem.Allocator;
const gnu = @import("patcher_gnu");
const stdio = @import("stdio.zig");

const Opts = struct {
    strip: ?usize = null,
    input: ?[]const u8 = null,
    directory: ?[]const u8 = null,
    reject_file: ?[]const u8 = null,
    dry_run: bool = false,
    binary: bool = false,
    backup: bool = false,
    backup_if_mismatch: ?bool = null,
    remove_empty: bool = false,
    suffix: ?[]const u8 = null,
    apply: gnu.Options = .{},
    operands: std.ArrayList([]const u8) = .empty,
    help: bool = false,
    version: bool = false,
};

/// GNU patch 2.8's long options (src/patch.c, longopts): what an
/// abbreviation is matched against, and the short letter each stands for.
const Long = struct { name: []const u8, arg: bool, short: u8 };
const longs = [_]Long{
    .{ .name = "backup", .arg = false, .short = 'b' },
    .{ .name = "prefix", .arg = true, .short = 'B' },
    .{ .name = "context", .arg = false, .short = 'c' },
    .{ .name = "directory", .arg = true, .short = 'd' },
    .{ .name = "ifdef", .arg = true, .short = 'D' },
    .{ .name = "ed", .arg = false, .short = 'e' },
    .{ .name = "remove-empty-files", .arg = false, .short = 'E' },
    .{ .name = "force", .arg = false, .short = 'f' },
    .{ .name = "fuzz", .arg = true, .short = 'F' },
    .{ .name = "get", .arg = true, .short = 'g' },
    .{ .name = "input", .arg = true, .short = 'i' },
    .{ .name = "ignore-whitespace", .arg = false, .short = 'l' },
    .{ .name = "merge", .arg = false, .short = 'm' },
    .{ .name = "normal", .arg = false, .short = 'n' },
    .{ .name = "forward", .arg = false, .short = 'N' },
    .{ .name = "output", .arg = true, .short = 'o' },
    .{ .name = "strip", .arg = true, .short = 'p' },
    .{ .name = "reject-file", .arg = true, .short = 'r' },
    .{ .name = "reverse", .arg = false, .short = 'R' },
    .{ .name = "quiet", .arg = false, .short = 's' },
    .{ .name = "silent", .arg = false, .short = 's' },
    .{ .name = "batch", .arg = false, .short = 't' },
    .{ .name = "set-time", .arg = false, .short = 'T' },
    .{ .name = "unified", .arg = false, .short = 'u' },
    .{ .name = "version", .arg = false, .short = 'v' },
    .{ .name = "version-control", .arg = true, .short = 'V' },
    .{ .name = "debug", .arg = true, .short = 'x' },
    .{ .name = "basename-prefix", .arg = true, .short = 'Y' },
    .{ .name = "suffix", .arg = true, .short = 'z' },
    .{ .name = "set-utc", .arg = false, .short = 'Z' },
    .{ .name = "dry-run", .arg = false, .short = 1 },
    .{ .name = "verbose", .arg = false, .short = 2 },
    .{ .name = "binary", .arg = false, .short = 3 },
    .{ .name = "help", .arg = false, .short = 4 },
    .{ .name = "backup-if-mismatch", .arg = false, .short = 5 },
    .{ .name = "no-backup-if-mismatch", .arg = false, .short = 6 },
    .{ .name = "posix", .arg = false, .short = 7 },
    .{ .name = "quoting-style", .arg = true, .short = 8 },
    .{ .name = "reject-format", .arg = true, .short = 9 },
    .{ .name = "read-only", .arg = true, .short = 10 },
    .{ .name = "follow-symlinks", .arg = false, .short = 11 },
};

/// GNU's short options and whether each takes a value
/// ("bB:cd:D:eEfF:g:i:lnNo:p:r:RstTuvV:x:Y:z:Z").
fn shortTakesArg(c: u8) ?bool {
    return switch (c) {
        'B', 'd', 'D', 'F', 'g', 'i', 'o', 'p', 'r', 'V', 'x', 'Y', 'z' => true,
        'b', 'c', 'e', 'E', 'f', 'l', 'n', 'N', 'R', 's', 't', 'T', 'u', 'v', 'Z' => false,
        else => null,
    };
}

const Usage = error{Usage};

const usage_text =
    \\Usage: patch [OPTION]... [ORIGFILE [PATCHFILE]]
    \\
    \\r-zig's patch (rzig): unified diffs, applied by GNU patch 2.8's rules.
    \\
    \\  -p NUM  --strip=NUM  Strip NUM leading components from file names.
    \\  -F LINES  --fuzz LINES  Set the fuzz factor to LINES for inexact matching.
    \\  -l  --ignore-whitespace  Ignore white space changes between patch and input.
    \\  -u  --unified  Interpret the patch as a unified difference (the only kind).
    \\  -N  --forward  Ignore patches that appear to be reversed or already applied.
    \\  -R  --reverse  Assume patches were created with old and new files swapped.
    \\  -i PATCHFILE  --input=PATCHFILE  Read patch from PATCHFILE instead of stdin.
    \\  -r FILE  --reject-file=FILE  Output rejects to FILE.
    \\  -E  --remove-empty-files  Remove output files that are empty after patching.
    \\  -b  --backup  Back up the original contents of each file.
    \\  --backup-if-mismatch  Back up if the patch does not match exactly.
    \\  --no-backup-if-mismatch  Back up mismatches only if otherwise requested.
    \\  -z SUFFIX  --suffix=SUFFIX  Append SUFFIX to the backup file name (default .orig).
    \\  -t  --batch  Ask no questions; assume reversed.
    \\  -f  --force  Ask no questions; assume unreversed.
    \\  -s  --quiet  --silent  Work silently unless an error occurs.
    \\  --dry-run  Do not actually change any files; just print what would happen.
    \\  --binary  Read and write data in binary mode (keep CR LF in the patch).
    \\  -d DIR  --directory=DIR  Change the working directory to DIR first.
    \\  -v  --version  Output version info.
    \\  --help  Output this help.
    \\
    \\Other GNU patch options (context, normal and ed diffs, -o, -D, merging,
    \\version-control backups) stop with exit status 2.
    \\
;

pub fn run(io: Io, arena: Allocator, env: *const std.process.Environ.Map, argv0: []const u8, args: []const []const u8) !u8 {
    var p: Patcher = .{ .io = io, .arena = arena, .prog = argv0 };
    var o: Opts = .{};
    parseArgs(arena, args, &o, &p.err_text) catch {
        try p.stderr(p.err_text);
        return 2;
    };
    if (o.help) {
        try p.stdout(usage_text);
        return 0;
    }
    if (o.version) {
        try p.stdout("patch (r-zig rzig) " ++ version ++ "\nApplies unified diffs by the rules of GNU patch 2.8.\n");
        return 0;
    }
    return p.main(env, o) catch |err| switch (err) {
        error.Fatal => 2,
        else => |e| return e,
    };
}

/// What `patch --version` names.
pub const version = "1.0";

/// The option values of `args` into `o`; a message in `err` for exit 2.
fn parseArgs(arena: Allocator, args: []const []const u8, o: *Opts, err: *[]const u8) (Usage || Allocator.Error)!void {
    var i: usize = 0;
    var only_operands = false;
    while (i < args.len) : (i += 1) {
        const a = args[i];
        if (only_operands or a.len < 2 or a[0] != '-') {
            try o.operands.append(arena, a);
            continue;
        }
        if (mem.eql(u8, a, "--")) {
            only_operands = true;
            continue;
        }
        if (mem.startsWith(u8, a, "--")) {
            const body = a[2..];
            const eq = mem.indexOfScalar(u8, body, '=');
            const name = body[0 .. eq orelse body.len];
            var found: ?Long = null;
            var ambiguous = false;
            for (longs) |l| {
                if (mem.eql(u8, l.name, name)) {
                    found = l;
                    ambiguous = false;
                    break;
                }
                if (mem.startsWith(u8, l.name, name)) {
                    if (found) |f| {
                        if (f.short != l.short) ambiguous = true;
                    } else found = l;
                }
            }
            if (ambiguous) {
                err.* = try std.fmt.allocPrint(arena, "patch: option '--{s}' is ambiguous\n", .{name});
                return error.Usage;
            }
            const l = found orelse {
                err.* = try std.fmt.allocPrint(arena, "patch: unrecognized option '--{s}' (not an option of GNU patch, so not of r-zig's patch either; see patch --help)\n", .{name});
                return error.Usage;
            };
            var value: ?[]const u8 = null;
            if (l.arg) {
                if (eq) |e| value = body[e + 1 ..] else if (i + 1 < args.len) {
                    i += 1;
                    value = args[i];
                } else {
                    err.* = try std.fmt.allocPrint(arena, "patch: option '--{s}' requires an argument\n", .{l.name});
                    return error.Usage;
                }
            } else if (eq != null) {
                err.* = try std.fmt.allocPrint(arena, "patch: option '--{s}' doesn't allow an argument\n", .{l.name});
                return error.Usage;
            }
            try option(arena, o, l.short, try std.fmt.allocPrint(arena, "--{s}", .{l.name}), value, err);
            continue;
        }
        // short options, bundled (-Np1)
        var k: usize = 1;
        while (k < a.len) : (k += 1) {
            const c = a[k];
            const takes = shortTakesArg(c) orelse {
                err.* = try std.fmt.allocPrint(arena, "patch: invalid option -- '{c}' (not an option of GNU patch, so not of r-zig's patch either; see patch --help)\n", .{c});
                return error.Usage;
            };
            var value: ?[]const u8 = null;
            if (takes) {
                if (k + 1 < a.len) {
                    value = a[k + 1 ..];
                } else if (i + 1 < args.len) {
                    i += 1;
                    value = args[i];
                } else {
                    err.* = try std.fmt.allocPrint(arena, "patch: option requires an argument -- '{c}'\n", .{c});
                    return error.Usage;
                }
            }
            try option(arena, o, c, try std.fmt.allocPrint(arena, "-{c}", .{c}), value, err);
            if (takes) break;
        }
    }
}

fn option(arena: Allocator, o: *Opts, c: u8, spelled: []const u8, value: ?[]const u8, err: *[]const u8) (Usage || Allocator.Error)!void {
    switch (c) {
        'b' => o.backup = true,
        'd' => o.directory = value.?,
        'E' => o.remove_empty = true,
        'f' => o.apply.force = true,
        'F' => o.apply.max_fuzz = try number(arena, value.?, "fuzz factor", err),
        'i' => o.input = value.?,
        'l' => o.apply.ignore_whitespace = true,
        'N' => o.apply.forward = true,
        'p' => o.strip = try number(arena, value.?, "strip count", err),
        'r' => o.reject_file = value.?,
        'R' => o.apply.reverse = true,
        's' => o.apply.verbosity = .silent,
        't' => o.apply.batch = true,
        'u' => {},
        'v' => o.version = true,
        'z' => o.suffix = value.?,
        1 => o.dry_run = true,
        3 => o.binary = true,
        4 => o.help = true,
        5 => o.backup_if_mismatch = true,
        6 => o.backup_if_mismatch = false,
        9 => if (!mem.eql(u8, value.?, "unified")) return unsupported(arena, try std.fmt.allocPrint(arena, "{s}={s}", .{ spelled, value.? }), err),
        else => return unsupported(arena, spelled, err),
    }
}

fn unsupported(arena: Allocator, spelled: []const u8, err: *[]const u8) (Usage || Allocator.Error) {
    err.* = try std.fmt.allocPrint(arena, "patch: option {s} is not supported by r-zig's patch (rzig), which applies unified diffs only (see patch --help)\n", .{spelled});
    return error.Usage;
}

fn number(arena: Allocator, s: []const u8, what: []const u8, err: *[]const u8) (Usage || Allocator.Error)!usize {
    return std.fmt.parseInt(usize, s, 10) catch {
        err.* = try std.fmt.allocPrint(arena, "patch: **** {s} {s} is not a number\n", .{ what, quote(arena, s) catch s });
        return error.Usage;
    };
}

/// quotearg with GNU patch's default shell quoting: a name with a
/// character outside the shell-safe set goes in single quotes.
fn quote(arena: Allocator, name: []const u8) Allocator.Error![]const u8 {
    var plain = name.len > 0;
    for (name) |c| switch (c) {
        'a'...'z', 'A'...'Z', '0'...'9', '%', '+', ',', '-', '.', '/', ':', '=', '@', '_', '^' => {},
        else => plain = false,
    };
    if (plain) return name;
    var out: std.ArrayList(u8) = .empty;
    try out.append(arena, '\'');
    for (name) |c| if (c == '\'') try out.appendSlice(arena, "'\\''") else try out.append(arena, c);
    try out.append(arena, '\'');
    return out.items;
}

const Patcher = struct {
    io: Io,
    arena: Allocator,
    prog: []const u8,
    err_text: []const u8 = "",
    out: std.ArrayList(u8) = .empty,
    base: Io.Dir = undefined,
    /// files this run wrote (GNU's CREATED): backed up once, rejects
    /// appended to
    created: std.StringHashMapUnmanaged(void) = .empty,
    reject_file_written: bool = false,
    some_failed: bool = false,

    fn stdout(p: *Patcher, s: []const u8) !void {
        stdio.writeAll(p.io, .stdout(), s) catch {};
    }

    fn stderr(p: *Patcher, s: []const u8) !void {
        stdio.writeAll(p.io, .stderr(), s) catch {};
    }

    fn say(p: *Patcher, comptime fmt: []const u8, args: anytype) !void {
        try gnu.printTo(p.arena, &p.out, fmt, args);
    }

    fn flush(p: *Patcher) !void {
        try p.stdout(p.out.items);
        p.out.clearRetainingCapacity();
    }

    /// fatal: the message on stderr after what was said, exit status 2.
    fn fatal(p: *Patcher, comptime fmt: []const u8, args: anytype) error{ Fatal, OutOfMemory } {
        p.flush() catch {};
        p.stderr(std.fmt.allocPrint(p.arena, "{s}: **** " ++ fmt ++ "\n", .{p.prog} ++ args) catch return error.OutOfMemory) catch {};
        return error.Fatal;
    }

    fn main(p: *Patcher, env: *const std.process.Environ.Map, o: Opts) !u8 {
        const io = p.io;
        const arena = p.arena;
        const posix = env.get("POSIXLY_CORRECT") != null;
        const vc = env.get("PATCH_VERSION_CONTROL") orelse env.get("VERSION_CONTROL");
        if (vc) |v| if (mem.eql(u8, v, "numbered") or mem.eql(u8, v, "t")) return p.fatal("version control {s} (numbered backups) is not supported by r-zig's patch (rzig)", .{try quote(arena, v)});
        const suffix = o.suffix orelse if (env.get("SIMPLE_BACKUP_SUFFIX")) |s| (if (s.len > 0) s else ".orig") else ".orig";
        const backup_if_mismatch = o.backup_if_mismatch orelse !posix;
        if (o.operands.items.len > 2) return p.fatal("{s} : extra operand", .{try quote(arena, o.operands.items[2])});
        const inname: ?[]const u8 = if (o.operands.items.len > 0) o.operands.items[0] else null;
        const patchname: ?[]const u8 = if (o.operands.items.len > 1) o.operands.items[1] else o.input;

        p.base = Io.Dir.cwd();
        if (o.directory) |d| p.base = Io.Dir.cwd().openDir(io, d, .{}) catch |err|
            return p.fatal("Can't change to directory {s} : {s}", .{ try quote(arena, d), errText(err) });

        const text = if (patchname == null or patchname.?.len == 0 or mem.eql(u8, patchname.?, "-")) blk: {
            var buf: [65536]u8 = undefined;
            var r = Io.File.stdin().readerStreaming(io, &buf);
            break :blk r.interface.allocRemaining(arena, .unlimited) catch |err| return p.fatal("read error : {t}", .{err});
        } else p.base.readFileAlloc(io, patchname.?, arena, .unlimited) catch |err|
            return p.fatal("Can't open patch file {s} : {s}", .{ try quote(arena, patchname.?), errText(err) });

        var why: []const u8 = "";
        const parsed = gnu.parse(arena, text, .{ .strip = o.strip, .binary = o.binary, .explicit_file = inname != null }, &why) catch |err| switch (err) {
            error.Unsupported => return p.fatal("{s}: r-zig's patch (rzig) applies unified diffs only", .{why}),
            else => |e| return e,
        };
        try p.out.appendSlice(arena, parsed.notes);

        for (parsed.sections) |sec| {
            try p.section(sec, o, inname, posix, backup_if_mismatch, suffix);
            try p.flush();
        }
        if (parsed.fatal) |f| return p.fatal("{s}", .{f});
        try p.flush();
        return if (p.some_failed) 1 else 0;
    }

    const Stat = struct { exists: bool, size: u64 = 0, regular: bool = false, mode: ?u32 = null };

    fn stat(p: *Patcher, path: []const u8) Stat {
        const st = p.base.statFile(p.io, path, .{ .follow_symlinks = false }) catch return .{ .exists = false };
        return .{
            .exists = true,
            .size = st.size,
            .regular = st.kind == .file,
            .mode = if (builtin.os.tag == .windows) null else @intCast(@backingInt(st.permissions) & 0o7777),
        };
    }

    /// prefix_components(name, true): the leading components of `name`
    /// that are directories.
    fn existingDirs(p: *Patcher, name: []const u8) usize {
        var count: usize = 0;
        var i: usize = 1;
        while (i < name.len) : (i += 1) {
            if (name[i] == '/' and name[i - 1] != '/') {
                const st = p.base.statFile(p.io, name[0..i], .{}) catch break;
                if (st.kind != .directory) break;
                count += 1;
            }
        }
        return count;
    }

    /// maybe_reverse
    fn maybeReverse(p: *Patcher, sec: gnu.Section, st: *gnu.State, o: Opts, name: []const u8, nonexistent: bool, is_empty: bool) !bool {
        const r = @intFromBool(st.reverse);
        const e = @intFromBool(is_empty);
        const n = @intFromBool(nonexistent);
        const looks_reversed = @intFromBool(!is_empty) < sec.nonexistent[r ^ e];
        if (is_empty and sec.nonexistent[r ^ n] == 1 and sec.nonexistent[(1 - r) ^ n] == 2) return false;
        if (looks_reversed) {
            const what = try std.fmt.allocPrint(p.arena, "The next patch{s} would {s} the file {s},\nwhich {s}!", .{
                if (st.reverse) ", when reversed," else "",
                if (nonexistent) "delete" else if (is_empty) "empty out" else "create",
                try quote(p.arena, name),
                if (nonexistent) "does not exist" else if (is_empty) "is already empty" else "already exists",
            });
            if (try gnu.okToReverse(p.arena, &p.out, st, o.apply, what)) st.reverse = !st.reverse;
        }
        return looks_reversed;
    }

    fn section(p: *Patcher, sec: gnu.Section, o: Opts, explicit: ?[]const u8, posix: bool, backup_if_mismatch: bool, suffix: []const u8) !void {
        const arena = p.arena;
        const silent = o.apply.verbosity == .silent;
        var st: gnu.State = .{ .reverse = o.apply.reverse, .input = &.{}, .input_size = 0 };

        // the file to patch (intuit_diff_type's tail)
        var inname: ?[]const u8 = explicit;
        var in: Stat = .{ .exists = false };
        if (explicit) |e| {
            in = p.stat(e);
            if (!in.exists or in.regular) _ = try p.maybeReverse(sec, &st, o, e, !in.exists, !in.exists or in.size == 0);
        } else {
            var names = sec.names;
            if (!posix and (names[gnu.old] != null or names[gnu.new] != null) and names[gnu.index] != null) names[gnu.index] = null;
            var stats: [3]Stat = .{ .{ .exists = false }, .{ .exists = false }, .{ .exists = false } };
            var last_named: ?usize = null;
            var first_existing: ?usize = null;
            for (0..3) |i| {
                const n = names[i] orelse continue;
                stats[i] = if (last_named != null and mem.eql(u8, names[last_named.?].?, n)) stats[last_named.?] else p.stat(n);
                if (stats[i].exists and first_existing == null) first_existing = i;
                last_named = i;
            }
            var i: ?usize = if (posix) first_existing else gnu.bestName(names, .{ !stats[0].exists, !stats[1].exists, !stats[2].exists });
            if (last_named) |z| {
                const pick = i orelse z;
                if ((i == null or stats[pick].regular) and try p.maybeReverse(sec, &st, o, names[pick].?, i == null, i == null or stats[pick].size == 0) and i == null) i = z;
            }
            if (i == null and sec.nonexistent[@intFromBool(st.reverse)] != 0) {
                var newdirs: [3]usize = .{ 0, 0, 0 };
                var min: usize = std.math.maxInt(usize);
                for (0..3) |k| if (names[k]) |n| {
                    newdirs[k] = gnu.components(n) - p.existingDirs(n);
                    min = @min(min, newdirs[k]);
                };
                i = gnu.bestName(names, .{ min < newdirs[0], min < newdirs[1], min < newdirs[2] });
            }
            if (i) |k| {
                inname = names[k];
                in = stats[k];
            }
        }

        // there_is_another_patch's messages (none after maybe_reverse
        // skipped the file)
        if (!silent and !st.skip_rest) {
            if (sec.indent != 0) try p.say("(Patch is indented {d} space{s}.)\n", .{ sec.indent, if (sec.indent == 1) "" else "s" });
            if (sec.strip_cr) try p.say("(Stripping trailing CRs from patch; use --binary to disable.)\n", .{});
            if (inname == null) {
                try p.say("can't find file to patch at input line {d}\n", .{sec.start_line});
                try p.say("{s}", .{if (o.strip == null) "Perhaps you should have used the -p or --strip option?\n" else "Perhaps you used the wrong -p or --strip option?\n"});
            }
        }
        if (inname == null and !st.skip_rest) {
            if (sec.leading.len > 0) {
                try p.say("The text leading up to this was:\n--------------------------\n", .{});
                var it = mem.splitScalar(u8, sec.leading, '\n');
                while (it.next()) |l| {
                    if (it.index == null) break;
                    try p.say("|{s}\n", .{l});
                }
                try p.say("--------------------------\n", .{});
            }
            if (o.apply.force or o.apply.batch) {
                try p.say("No file to patch.  Skipping patch.\n", .{});
            } else {
                try p.say("File to patch: \nSkip this patch? [y] \n", .{});
                if (!silent) try p.say("Skipping patch.\n", .{});
            }
            st.skip_rest = true;
        }
        if (st.skip_rest) p.some_failed = true;

        const outname: ?[]const u8 = if (st.skip_rest) null else inname;
        var input: []const u8 = "";
        if (!st.skip_rest) {
            if (in.exists and !in.regular) {
                try p.say("File {s} is not a regular file -- refusing to patch\n", .{try quote(arena, inname.?)});
                st.skip_rest = true;
                p.some_failed = true;
            } else if (in.exists) {
                input = p.base.readFileAlloc(p.io, inname.?, arena, .unlimited) catch |err|
                    return p.fatal("Can't open file {s} : {s}", .{ try quote(arena, inname.?), errText(err) });
            }
        }
        st.input = try gnu.splitLines(arena, input);
        st.input_size = input.len;
        if (!st.skip_rest and !silent) try p.say("{s} file {s}\n", .{ if (o.dry_run) "checking" else "patching", try quote(arena, outname.?) });

        var res: gnu.Applied = .{};
        try gnu.apply(arena, &p.out, sec, &st, o.apply, &res);
        if (sec.fatal) |f| return p.fatal("{s}", .{f});

        // and put the output where desired
        if (!st.skip_rest) {
            const name = outname.?;
            const r = @intFromBool(st.reverse);
            const backup = o.backup or (backup_if_mismatch and (res.mismatch or res.failed != 0));
            if (res.zero_output and (o.remove_empty or (sec.nonexistent[1 - r] == 2 and !posix))) {
                if (!o.dry_run) try p.remove(name, backup, suffix);
            } else {
                if (!res.zero_output and sec.nonexistent[1 - r] == 2 and (o.remove_empty or !posix)) {
                    p.some_failed = true;
                    if (!silent) try p.say("Not deleting file {s} as content differs from patch\n", .{try quote(arena, name)});
                }
                if (!o.dry_run) {
                    const old_mode = sec.modes[r];
                    const new_mode = sec.modes[1 - r];
                    const set_mode = new_mode != 0 and old_mode != new_mode;
                    if (res.failed < res.hunks or set_mode) {
                        const mode: ?u32 = if (set_mode) new_mode & 0o777 else in.mode;
                        try p.replace(name, in, res.output.items, mode, backup, suffix);
                    } else if (backup) {
                        const now = p.stat(name);
                        if (!now.exists) try p.say("Cannot stat file {s}, skipping backup\n", .{name}) else try p.backupCopy(name, now, suffix);
                    }
                }
            }
        }

        if (res.failed != 0) {
            p.some_failed = true;
            try p.say("{d} out of {d} hunk{s} {s}", .{ res.failed, res.hunks, if (res.hunks == 1) "" else "s", if (st.skip_rest) "ignored" else "FAILED" });
            if (outname != null and !(o.reject_file != null and mem.eql(u8, o.reject_file.?, "-"))) {
                const rej = o.reject_file orelse try std.fmt.allocPrint(arena, "{s}.rej", .{outname.?});
                if (!o.dry_run) {
                    try p.say(" -- saving rejects to file {s}\n", .{try quote(arena, rej)});
                    const append = if (o.reject_file != null) p.reject_file_written else p.created.contains(rej) and p.stat(rej).exists;
                    try p.writeReject(rej, res.rej.items, append);
                    if (o.reject_file != null) p.reject_file_written = true;
                } else try p.say("\n", .{});
            } else try p.say("\n", .{});
        }
    }

    fn markCreated(p: *Patcher, path: []const u8) !void {
        try p.created.put(p.arena, try p.arena.dupe(u8, path), {});
    }

    fn makeParents(p: *Patcher, path: []const u8) void {
        if (std.fs.path.dirnamePosix(path)) |d| p.base.createDirPath(p.io, d) catch {};
    }

    /// create_backup: `name` (as `st` says it is) to name+suffix, once per
    /// run; a file that did not exist gives an empty backup. The original
    /// moves when `move`, else it is copied.
    fn backupFile(p: *Patcher, name: []const u8, st: Stat, suffix: []const u8, move: bool) !void {
        if (st.exists and p.created.contains(name)) return;
        const bak = try std.fmt.allocPrint(p.arena, "{s}{s}", .{ name, suffix });
        if (!st.exists) {
            p.makeParents(bak);
            p.base.writeFile(p.io, .{ .sub_path = bak, .data = "" }) catch |err|
                return p.fatal("Can't create file {s} : {s}", .{ try quote(p.arena, bak), errText(err) });
            return;
        }
        if (move) {
            p.base.rename(name, p.base, bak, p.io) catch |err|
                return p.fatal("Can't rename file {s} to {s} : {s}", .{ try quote(p.arena, name), try quote(p.arena, bak), errText(err) });
            return;
        }
        const data = p.base.readFileAlloc(p.io, name, p.arena, .unlimited) catch |err|
            return p.fatal("Can't open file {s} : {s}", .{ try quote(p.arena, name), errText(err) });
        try p.writeWithMode(bak, data, st.mode);
    }

    fn backupCopy(p: *Patcher, name: []const u8, st: Stat, suffix: []const u8) !void {
        try p.backupFile(name, st, suffix, false);
    }

    fn writeWithMode(p: *Patcher, path: []const u8, data: []const u8, mode: ?u32) !void {
        var flags: Io.Dir.CreateFileOptions = .{};
        if (builtin.os.tag != .windows) if (mode) |m| {
            flags.permissions = @fromBackingInt(@intCast(m));
        };
        p.base.writeFile(p.io, .{ .sub_path = path, .data = data, .flags = flags }) catch |err|
            return p.fatal("Can't create file {s} : {s}", .{ try quote(p.arena, path), errText(err) });
        // the mode exactly, past the umask, as GNU's fchmod
        if (builtin.os.tag != .windows) if (mode) |m| {
            const f = p.base.openFile(p.io, path, .{}) catch return;
            defer f.close(p.io);
            f.setPermissions(p.io, @fromBackingInt(@intCast(m))) catch {};
        };
    }

    /// The patched file in place of `name`: written beside it, the
    /// original backed up (moved) when asked, then renamed over it.
    fn replace(p: *Patcher, name: []const u8, in: Stat, data: []const u8, mode: ?u32, backup: bool, suffix: []const u8) !void {
        p.makeParents(name);
        const tmp = try std.fmt.allocPrint(p.arena, "{s}.rzig-patch-tmp", .{name});
        try p.writeWithMode(tmp, data, mode);
        const now = p.stat(name);
        if (backup) try p.backupFile(name, if (now.exists) now else in, suffix, true);
        p.base.rename(tmp, p.base, name, p.io) catch |err|
            return p.fatal("Can't rename file {s} to {s} : {s}", .{ try quote(p.arena, tmp), try quote(p.arena, name), errText(err) });
        try p.markCreated(name);
    }

    /// A deleted file: moved to its backup or removed, then its empty
    /// parent directories (removedirs).
    fn remove(p: *Patcher, name: []const u8, backup: bool, suffix: []const u8) !void {
        const now = p.stat(name);
        if (backup) {
            try p.backupFile(name, now, suffix, true);
        } else if (now.exists) {
            p.base.deleteFile(p.io, name) catch |err|
                return p.fatal("Can't remove file {s} : {s}", .{ try quote(p.arena, name), errText(err) });
        }
        _ = p.created.remove(name);
        var i = name.len;
        while (i > 0) : (i -= 1) {
            if (name[i - 1] == '/' and i - 1 > 0 and name[i - 2] != '/') p.base.deleteDir(p.io, name[0 .. i - 1]) catch {};
        }
    }

    fn writeReject(p: *Patcher, rej: []const u8, text: []const u8, append: bool) !void {
        var data = text;
        if (append) {
            const before = p.base.readFileAlloc(p.io, rej, p.arena, .unlimited) catch "";
            data = try mem.concat(p.arena, u8, &.{ before, text });
        }
        p.makeParents(rej);
        try p.writeWithMode(rej, data, null);
        try p.markCreated(rej);
    }
};

fn errText(err: anyerror) []const u8 {
    return switch (err) {
        error.FileNotFound => "No such file or directory",
        error.AccessDenied, error.PermissionDenied => "Permission denied",
        error.NotDir => "Not a directory",
        error.IsDir => "Is a directory",
        else => @errorName(err),
    };
}

const testing = std.testing;

test "options: bundles, -p forms, abbreviations; unknown and unsupported ones stop with their name" {
    var a = std.heap.ArenaAllocator.init(testing.allocator);
    defer a.deinit();
    const ar = a.allocator();
    var err: []const u8 = "";
    var o: Opts = .{};
    try parseArgs(ar, &.{ "-Np1", "--dry", "-i", "x.diff", "--strip=2", "file.c" }, &o, &err);
    try testing.expect(o.apply.forward and o.dry_run);
    try testing.expectEqual(@as(?usize, 2), o.strip);
    try testing.expectEqualStrings("x.diff", o.input.?);
    try testing.expectEqualStrings("file.c", o.operands.items[0]);
    o = .{};
    try parseArgs(ar, &.{ "-p", "0", "--no-backup-if-mismatch", "-F", "3" }, &o, &err);
    try testing.expectEqual(@as(?usize, 0), o.strip);
    try testing.expectEqual(@as(?bool, false), o.backup_if_mismatch);
    try testing.expectEqual(@as(usize, 3), o.apply.max_fuzz);
    o = .{};
    try testing.expectError(error.Usage, parseArgs(ar, &.{"--frobnicate"}, &o, &err));
    try testing.expect(mem.indexOf(u8, err, "'--frobnicate'") != null);
    try testing.expectError(error.Usage, parseArgs(ar, &.{ "-o", "out" }, &o, &err));
    try testing.expect(mem.indexOf(u8, err, "option -o is not supported") != null);
    try testing.expectError(error.Usage, parseArgs(ar, &.{"--merge"}, &o, &err));
    try testing.expect(mem.indexOf(u8, err, "option --merge is not supported") != null);
    try testing.expectError(error.Usage, parseArgs(ar, &.{"-q"}, &o, &err));
    try testing.expect(mem.indexOf(u8, err, "'q'") != null);
    try testing.expectError(error.Usage, parseArgs(ar, &.{"--re"}, &o, &err));
    try testing.expect(mem.indexOf(u8, err, "ambiguous") != null);
    try testing.expectError(error.Usage, parseArgs(ar, &.{ "-p", "x" }, &o, &err));
}

test "quoting: shell-safe names as they are, others in single quotes" {
    var a = std.heap.ArenaAllocator.init(testing.allocator);
    defer a.deinit();
    try testing.expectEqualStrings("src/a-b_c.txt", try quote(a.allocator(), "src/a-b_c.txt"));
    try testing.expectEqualStrings("'a b'", try quote(a.allocator(), "a b"));
    try testing.expectEqualStrings("'it'\\''s'", try quote(a.allocator(), "it's"));
}
