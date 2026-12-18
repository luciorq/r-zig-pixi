//! What the applets ask of the outside world: the environment, the file
//! system, other programs, where rzig runs and what it compiles for. One
//! per run; everything it hands out lives in `arena` until rzig exits or
//! execs.
const Ctx = @This();

const std = @import("std");
const builtin = @import("builtin");
const mem = std.mem;
const Io = std.Io;
const Allocator = mem.Allocator;
const stdio = @import("stdio.zig");
const rzig_target = @import("target.zig");
const onoff = @import("onoff.zig");

pub const Os = enum {
    linux,
    macos,
    windows,
    /// wasm modules Emscripten's JavaScript loads (emscripten.zig): a
    /// target only, never where rzig runs (S11-D14)
    emscripten,
    other,

    /// The OS rzig runs on: the one its binary is built for.
    pub const host: Os = .fromTag(builtin.os.tag);

    pub fn fromTag(comptime tag: std.Target.Os.Tag) Os {
        return switch (tag) {
            .linux => .linux,
            .macos => .macos,
            .windows => .windows,
            .emscripten => .emscripten,
            else => .other,
        };
    }
};

io: Io,
arena: Allocator,
env: *std.process.Environ.Map,
/// Where rzig runs, for the conventions it reads at run time: TEMP or
/// TMPDIR, HOME or R_USER, paths compared ignoring case, a conda
/// environment's Library/, the shell and make R runs, the `.exe` of the
/// tools it names. Os.host, except in dry-run, where RZIG_OS sets it
/// with the target (`native`, main.zig). The mechanics fixed when rzig is
/// compiled (PATH separator, `\` in the OS's paths, exec or spawn, file
/// modes, signals) read builtin.os.tag and never follow it.
host: Os = .host,
/// What rzig compiles for (target.zig): flags, library suffixes, link
/// rules, R_ARCH, import libraries. Target.own, given at rzig's build;
/// RZIG_OS sets its OS in dry-run, and unit tests set either part to
/// check another platform's command lines.
target: rzig_target.Target = .own,
/// The shim this run stands for, in messages ("zig-cc", ...).
name: []const u8,
/// This binary's own path (symlinks resolved, `/` separators), from which
/// environment.zig finds the environment; null when the OS would not say.
self_exe: ?[]const u8 = null,
/// What asks macOS for the SDK. A test hook may point it elsewhere.
xcrun: []const u8 = "/usr/bin/xcrun",
/// The command that runs zig (find_zig.zig), for main.zig's run. main.zig
/// sets it, null when there is no zig (a command that runs zig then
/// stops, naming the compilers group); unit tests leave it null or point
/// it at a stand-in.
zig: ?[]const []const u8 = null,
/// Unit tests collect `warn`'s messages here instead of stderr.
warnings: ?*std.ArrayList(u8) = null,
/// Unit tests collect `echo`'s lines here instead of stdout (the test
/// runner talks to zig build on its stdout).
echoed: ?*std.ArrayList(u8) = null,
/// Files the command writes that nobody keeps (a Windows link's import
/// library, windows.implib): main.zig's run deletes them when the command
/// is done. Windows only, where rzig waits for the command; on unix it
/// becomes the command (execve), and only a dry run adds to this there.
/// After a command of several steps (`steps`, zig-fc's split), which rzig
/// waits for on every OS, they are deleted too.
discard: std.ArrayList([]const u8) = .empty,
/// environment.named's answers (R_ZIG_EXTRA_ENV, R_ZIG_TOOLCHAIN_ENV):
/// a variable's value and the real path it resolved to, null when it did
/// not, so that a path that does not resolve is warned about once per
/// command however often the environments are asked for (b14-review B7).
/// Keyed by the value, so a test that changes the variable gets a fresh
/// answer.
env_roots: std.ArrayList(EnvRoot) = .empty,
/// Variables rzig put into `env` for the command (the core's NOICF rule's
/// _LINK_): main.zig's run then hands `env` to zig, and RZIG_TRACE shows
/// them before zig's line.
env_set: std.ArrayList([]const u8) = .empty,
/// RZIG_PRINT_ARGV: nothing will run (main.zig). zig-fc's split then
/// names its temporary directory `rzig-fc-dryrun`, so the printed
/// commands are the same on every run, and nothing creates it.
dry_run: bool = false,
/// The switches `on` warned about (a value neither on nor off), so that
/// a switch several parts of a command read (RZIG_TRACE) warns once.
switches_warned: std.ArrayList([]const u8) = .empty,
/// rzig as rustc's dlltool (main.zig's `quiet`): the warnings of a
/// command that goes on are not printed (a switch's value that is neither
/// on nor off, `on`; a path variable that does not resolve,
/// environment.named), as rustc takes any stderr of dlltool as its
/// failure (b15-langs F16, final review RZ-1). What stops the command is
/// still said.
quiet: bool = false,

/// rzig as built on and for `os`, as on the six platforms R is built for,
/// where the host and the target's OS are one: RZIG_OS's dry runs
/// (main.zig) and unit tests that check another OS's rules.
pub fn native(ctx: *Ctx, os: Os) void {
    ctx.host = os;
    ctx.target.os = os;
}

pub const EnvRoot = struct { name: []const u8, value: []const u8, root: ?[]const u8 };

/// `${NAME:-}`: the shims treat unset and empty alike.
pub fn getenv(ctx: *const Ctx, name: []const u8) ?[]const u8 {
    const v = ctx.env.get(name) orelse return null;
    return if (v.len == 0) null else v;
}

/// Whether the on/off switch `name` is on (onoff.zig, the rule for every
/// R_ZIG_* and RZIG_* switch): 1, true or yes, any case. Any value but
/// those and empty, 0, false or no is off, with a warning naming the
/// variable, once per run.
pub fn on(ctx: *Ctx, name: []const u8) bool {
    const v = ctx.env.get(name);
    return switch (onoff.parse(v)) {
        .on => true,
        .off => false,
        .other => {
            for (ctx.switches_warned.items) |w| {
                if (mem.eql(u8, w, name)) break;
            } else {
                ctx.switches_warned.append(ctx.arena, name) catch {};
                if (!ctx.quiet) ctx.warn(onoff.message, .{ name, v.? });
            }
            return false;
        },
    };
}

fn kind(ctx: *const Ctx, path: []const u8) ?Io.File.Kind {
    if (path.len == 0) return null;
    const st = Io.Dir.cwd().statFile(ctx.io, path, .{}) catch return null;
    return st.kind;
}

/// `[ -f path ]`: a regular file, symlinks followed.
pub fn isFile(ctx: *const Ctx, path: []const u8) bool {
    return ctx.kind(path) == .file;
}

/// `[ -d path ]`
pub fn isDir(ctx: *const Ctx, path: []const u8) bool {
    return ctx.kind(path) == .directory;
}

/// `[ -e path ]`
pub fn exists(ctx: *const Ctx, path: []const u8) bool {
    return ctx.kind(path) != null;
}

pub fn fmt(ctx: *const Ctx, comptime f: []const u8, args: anytype) Allocator.Error![]const u8 {
    return std.fmt.allocPrint(ctx.arena, f, args);
}

/// Messages go to stderr prefixed with the shim's name, as the bash
/// shims' did. Written at once, as `echo` is: std.debug.print writes in
/// 64-byte pieces, and tier1.zig's echo of a parallel job could land
/// between them (RZIG_TRACE lines, which pkg-parity compares).
pub fn warn(ctx: *const Ctx, comptime f: []const u8, args: anytype) void {
    if (ctx.warnings) |w| {
        w.print(ctx.arena, "{s}: " ++ f ++ "\n", .{ctx.name} ++ args) catch {};
        return;
    }
    const text = ctx.fmt("{s}: " ++ f ++ "\n", .{ctx.name} ++ args) catch {
        std.debug.print("{s}: " ++ f ++ "\n", .{ctx.name} ++ args);
        return;
    };
    stdio.writeAll(ctx.io, .stderr(), text) catch {};
}

/// A command line on stdout before the command runs, as make echoes its
/// recipes (tier1.zig): written at once, so it comes before what the
/// command prints.
pub fn echo(ctx: *const Ctx, line: []const u8) void {
    if (ctx.echoed) |e| {
        e.print(ctx.arena, "{s}\n", .{line}) catch {};
        return;
    }
    const text = ctx.fmt("{s}\n", .{line}) catch return;
    stdio.writeAll(ctx.io, .stdout(), text) catch {};
}

/// What an applet runs: zig, with these arguments after its own path
/// (main.zig finds zig), or another program, a whole command (zig-fc's flang), or several of
/// those in order.
pub const Command = union(enum) {
    zig: []const []const u8,
    program: []const []const u8,
    /// A call that compiles sources and links (zig-fc's split,
    /// fortran.zig): each step in order until one fails, that step's exit
    /// code, then `tmp` (the steps' objects) removed, whatever happened.
    steps: struct { steps: []const Step, tmp: []const u8 },
};

/// One step of `Command.steps`: zig's arguments or a whole command, as
/// in Command.
pub const Step = union(enum) {
    zig: []const []const u8,
    program: []const []const u8,
};

pub const Output = struct {
    /// It ran and exited 0.
    ok: bool,
    /// What it printed, with the trailing newlines removed as `$(...)`
    /// does; "" when it could not run.
    stdout: []const u8,
    /// Why it did not run to an exit of its own, for check.zig's "did not
    /// run": the error that kept it from starting (InvalidExe for a file
    /// that is no program), or the signal that ended it. null when it
    /// exited, whatever its code.
    not_run: ?[]const u8 = null,
};

/// `argv > /dev/null`: run a program, its stdin and stdout discarded, its
/// stderr passed on (what it says when it fails is the user's to see).
/// Whether it ran and exited 0. argv[0] as for `capture`.
pub fn succeeds(ctx: *const Ctx, argv: []const []const u8) bool {
    var child = std.process.spawn(ctx.io, .{
        .argv = argv,
        .stdin = .ignore,
        .stdout = .ignore,
        .stderr = .inherit,
        .create_no_window = true,
    }) catch return false;
    const term = child.wait(ctx.io) catch return false;
    return switch (term) {
        .exited => |code| code == 0,
        else => false,
    };
}

/// `$(argv 2>/dev/null)`: run a program, its stdin and stderr discarded,
/// and keep its standard output. argv[0] should be a path (see
/// find_zig.onPath): a bare name would be looked up in rzig's own PATH, not
/// in `ctx.env`'s.
pub fn capture(ctx: *const Ctx, argv: []const []const u8) Output {
    var child = std.process.spawn(ctx.io, .{
        .argv = argv,
        .stdin = .ignore,
        .stdout = .pipe,
        .stderr = .ignore,
        .create_no_window = true,
    }) catch |err| return .{ .ok = false, .stdout = "", .not_run = @errorName(err) };
    defer child.kill(ctx.io);
    var buf: [4096]u8 = undefined;
    var r = child.stdout.?.readerStreaming(ctx.io, &buf);
    const out = mem.trimEnd(u8, r.interface.allocRemaining(ctx.arena, .limited(1 << 20)) catch "", "\n");
    const term = child.wait(ctx.io) catch |err| return .{ .ok = false, .stdout = out, .not_run = @errorName(err) };
    return switch (term) {
        .exited => |code| .{ .ok = code == 0, .stdout = out },
        .signal => |sig| .{ .ok = false, .stdout = out, .not_run = ctx.fmt("killed by signal {d}", .{@backingInt(sig)}) catch "killed by a signal" },
        .stopped => |sig| .{ .ok = false, .stdout = out, .not_run = ctx.fmt("stopped by signal {d}", .{@backingInt(sig)}) catch "stopped by a signal" },
        .unknown => |status| .{ .ok = false, .stdout = out, .not_run = ctx.fmt("ended with status {d}", .{status}) catch "ended with an unknown status" },
    };
}

// ---------------------------------------------------------------------------

const testing = std.testing;
const testutil = @import("testutil.zig");

test "on: the on/off rule; any other value is off with one warning naming the variable" {
    var f: testutil.Fixture = undefined;
    try f.init(.linux);
    defer f.deinit();
    const name = "RZIG_TEST_SWITCH";
    try testing.expect(!f.ctx.on(name));
    for ([_][]const u8{ "1", "true", "TRUE", "yes", "YES" }) |v| {
        try f.env.put(name, v);
        try testing.expect(f.ctx.on(name));
    }
    for ([_][]const u8{ "", "0", "false", "False", "no" }) |v| {
        try f.env.put(name, v);
        try testing.expect(!f.ctx.on(name));
    }
    try testing.expectEqualStrings("", f.takeWarnings());
    try f.env.put(name, "maybe");
    try testing.expect(!f.ctx.on(name));
    try testing.expect(!f.ctx.on(name));
    try testing.expectEqualStrings("rzig-test: RZIG_TEST_SWITCH='maybe' is neither on (1, true, yes) nor off (0, false, no, empty): taken as off\n", f.takeWarnings());
}
