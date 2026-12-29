//! Process substitution without a fork: `<(cmd)` and `>(cmd)`.
//!
//! bash starts `cmd` at the same time as the command that uses the word and gives
//! that command a name (/dev/fd/N) for the pipe between them. Here nothing runs at
//! the same time, so:
//!
//! - `<(cmd)` runs `cmd` to its end when the word is expanded, on a copy of the
//!   shell's state with its standard output in memory, writes what it printed into
//!   a temporary file (TMPDIR, as the buffers of programs are) and the word is that
//!   file's path. The file is removed when the command that used the word has
//!   ended (a command, a compound command with its redirections, one stage of a
//!   pipeline).
//! - `>(cmd)` made by an `exec` with redirections only (`exec > >(tee log) 2>&1`) lasts: the
//!   file is read when the shell ends and `cmd` then runs on all of it, its output going to the
//!   shell's own standard output and error (so it comes after everything else).
//! - `>(cmd)` makes an empty temporary file and the word is its path. When the
//!   command that used the word has ended (and its redirections are undone, so
//!   `cmd`'s output goes where the command's would have), `cmd` runs on a copy of
//!   the state with the file's content as its standard input, and the file is
//!   removed.
//!
//! What follows from that. `cmd` of a `<( )` has run completely before the command
//! starts (the order of several is left to right, and a `<( )` that prints on standard
//! error does so first); the command cannot see more of the output while `cmd` runs, and a
//! `cmd` that never ends (`<(yes)`) never ends here. The `cmd` of a `>( )` runs
//! after the command: in `cmd > >(logger)` and `tee >(cmd)` its output comes after the
//! command's own, where bash interleaves them; it reads all of what was written
//! at once. The word names a regular file, not a pipe: a program that seeks in
//! it works, and one that opens it twice reads it twice. The status of `cmd` is
//! dropped (as bash drops it). On Windows a file that is still open when the
//! command ends stays in the temporary directory. Only the commands, the
//! `for` lists, `[[ ]]` and the redirection targets of the one command see the
//! file: a `x=<(cmd)` that is used by a later command finds it gone.
const std = @import("std");
const parse = @import("sh_parse.zig");
const state = @import("sh_state.zig");
const exec = @import("sh_exec.zig");
const Shell = state.Shell;

/// The word `<(cmd)` or `>(cmd)` stands for.
pub fn make(sh: *Shell, ps: parse.ProcSub) anyerror![]const u8 {
    const g = sh.g;
    const t = try exec.makeTemp(sh);
    if (!ps.out) {
        const sub = try sh.clone();
        defer sub.release();
        const ob = try g.newOutBuf();
        sub.fds[1] = .{ .outbuf = ob };
        _ = try exec.finish(sub, exec.runList(sub, ps.body));
        t.file.writePositionalAll(g.io, ob.w.written(), 0) catch {};
        t.file.close(g.io);
        try g.procsubs.append(g.arena, .{ .path = t.path });
    } else {
        t.file.close(g.io);
        try g.procsubs.append(g.arena, .{ .path = t.path, .body = ps.body });
    }
    return t.path;
}

/// Ends the process substitutions made since `mark`: the `>( )` commands run, the files go.
pub fn finishAll(sh: *Shell, mark: usize) void {
    const g = sh.g;
    if (g.procsubs.items.len <= mark) {
        g.keep_ps = false;
        return;
    }
    const mine = g.arena.dupe(state.ProcSub, g.procsubs.items[mark..]) catch return;
    g.procsubs.shrinkRetainingCapacity(mark);
    // `exec > >(cmd)`: the redirection outlives the command, so does the file (run at the end)
    const keep = g.keep_ps;
    g.keep_ps = false;
    for (mine) |p| {
        if (keep and p.body != null) {
            g.ps_persist.append(g.arena, p) catch {};
            continue;
        }
        if (p.body) |body| {
            const data = sh.cwd.dir.readFileAlloc(g.io, p.path, g.arena, .unlimited) catch "";
            const sub = sh.clone() catch continue;
            defer sub.release();
            const ib = g.newInBuf(data) catch continue;
            sub.fds[0] = .{ .inbuf = ib };
            _ = exec.finish(sub, exec.runList(sub, body)) catch {};
            g.flushAll();
        }
        sh.cwd.dir.deleteFile(g.io, p.path) catch {};
    }
}

/// The shell closes a stream (`exec 3>&-`): when it is the file of a `>( )` that outlived its
/// command, the command of that substitution runs now on what was written.
pub fn closed(sh: *Shell, fs: *state.FileStream) void {
    const g = sh.g;
    var i: usize = 0;
    while (i < g.ps_persist.items.len) : (i += 1) {
        const p = g.ps_persist.items[i];
        if (p.fs != fs) continue;
        _ = g.ps_persist.orderedRemove(i);
        fs.flush();
        runOne(sh, p, false);
        return;
    }
}

fn runOne(sh: *Shell, p: state.ProcSub, at_exit: bool) void {
    const g = sh.g;
    const body = p.body orelse return;
    const data = sh.cwd.dir.readFileAlloc(g.io, p.path, g.arena, .unlimited) catch "";
    if (sh.clone()) |sub| {
        defer sub.release();
        if (g.newInBuf(data)) |ib| {
            sub.fds[0] = .{ .inbuf = ib };
            if (at_exit) {
                // the shell's own streams: the table of the shell now may have been redirected for good
                sub.fds[1] = .{ .base = 1 };
                sub.fds[2] = .{ .base = 2 };
            }
            _ = exec.finish(sub, exec.runList(sub, body)) catch {};
        } else |_| {}
    } else |_| {}
    g.flushAll();
    sh.cwd.dir.deleteFile(g.io, p.path) catch {};
}

/// At the end of the shell: the `>( )` commands of an `exec` run on what was written to their files.
pub fn finishPersistent(sh: *Shell) void {
    const g = sh.g;
    const list = g.arena.dupe(state.ProcSub, g.ps_persist.items) catch return;
    g.ps_persist.clearRetainingCapacity();
    for (list) |p| runOne(sh, p, true);
}
