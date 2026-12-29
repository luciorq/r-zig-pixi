//! End-to-end checks run on every OS: scripts that use several applets
//! together the way R's build does (pipelines, here-documents, functions,
//! find -exec, sed -i, sort -o onto its own input, cp -R). Each script's
//! output must be the same bytes on linux, macOS and Windows.
const std = @import("std");
const Io = std.Io;
const applet = @import("applet.zig");
const sh = @import("sh.zig");
const table = @import("table.zig");

const Result = struct { out: []const u8, err: []const u8, status: u8 };

/// `sh -c script` in an empty directory with the whole table of applets.
fn runAll(arena: std.mem.Allocator, script: []const u8) !Result {
    var env: std.process.Environ.Map = .init(arena);
    const in = try arena.create(Io.Reader);
    in.* = .fixed("");
    const out = try arena.create(Io.Writer.Allocating);
    out.* = .init(arena);
    const err = try arena.create(Io.Writer.Allocating);
    err.* = .init(arena);
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var ctx: applet.Ctx = .{
        .io = std.testing.io,
        .arena = arena,
        .env = &env,
        .name = "sh",
        .in = in,
        .out = &out.writer,
        .err = &err.writer,
        .cwd = tmp.dir,
        .table = &table.entries,
    };
    const st = try sh.run(&ctx, &.{ "-c", script });
    return .{ .out = out.written(), .err = err.written(), .status = st };
}

fn check(script: []const u8, want: []const u8) !void {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const r = try runAll(arena_state.allocator(), script);
    if (!std.mem.eql(u8, want, r.out) or r.status != 0)
        std.debug.print("e2e status {d}\nstderr: {s}\n", .{ r.status, r.err });
    try std.testing.expectEqualStrings(want, r.out);
    try std.testing.expectEqual(@as(u8, 0), r.status);
}

test "e2e: a pipeline of five applets" {
    try check("printf 'b\\na\\nc\\na\\n' | sort | uniq -c | sed 's/^ *//' | tr a-z A-Z | head -n 2", "2 A\n1 B\n");
    try check("printf 'a b\\nc\\n' | xargs echo | wc -l | tr -d ' '; seq 1 5 | awk '{s+=$1} END{print s}' | cat | grep -c 15", "1\n1\n");
}

test "e2e: a here-document read by a function" {
    try check(
        \\f() { while read l; do echo "<$l>"; done; }
        \\x=7
        \\f <<EOF
        \\one
        \\two $((1+2)) $x
        \\EOF
        \\f <<'EOF'
        \\raw $x
        \\EOF
        \\
    , "<one>\n<two 3 7>\n<raw $x>\n");
}

test "e2e: find with -exec and -print, in a tree made by mkdir -p" {
    try check(
        \\mkdir -p d/e
        \\echo x > d/a.txt; echo y > d/e/b.txt; echo z > d/e/c.dat
        \\find d -name '*.txt' -exec cat {} \; | sort
        \\find d -type f | sort
        \\find d -name '*.txt' -exec echo {} + | tr ' ' '\n' | sort
        \\find d -type d | sort
        \\
    , "x\ny\nd/a.txt\nd/e/b.txt\nd/e/c.dat\nd/a.txt\nd/e/b.txt\nd\nd/e\n");
}

test "e2e: sed -i, with and without a backup, and sort -o onto its own input" {
    try check(
        \\printf 'a\nb\n' > s.txt
        \\sed -i 's/a/X/' s.txt; cat s.txt
        \\sed -i.bak 's/b/Y/' s.txt; cat s.txt s.txt.bak
        \\printf '3\n1\n2\n' > n
        \\sort -o n n; cat n
        \\sort -r n -o n; cat n
        \\ls | sort | tr '\n' ' '; echo
        \\
    , "X\nb\nX\nY\nX\nb\n1\n2\n3\n3\n2\n1\nn s.txt s.txt.bak \n");
}

test "e2e: cp -R of a tree, then a comparison" {
    try check(
        \\mkdir -p t/a/b; echo 1 > t/a/b/f; echo 2 > t/g
        \\cp -R t u
        \\find u | sort
        \\cat u/a/b/f u/g
        \\diff -r t u && echo same
        \\cmp t/g u/g && echo same2
        \\cp -R t/. v 2>/dev/null || { mkdir v; cp -R t/. v; }
        \\find v | sort
        \\mv u w; ls w | tr '\n' ' '; echo
        \\rm -rf t; test ! -e t && echo gone
        \\
    , "u\nu/a\nu/a/b\nu/a/b/f\nu/g\n1\n2\nsame\nsame2\nv\nv/a\nv/a/b\nv/a/b/f\nv/g\na g \ngone\n");
}

test "e2e: set -e, case, command substitution, tee and redirections" {
    try check(
        \\set -e
        \\v=$(printf 'abc\n' | tee t1 | tr a-c A-C)
        \\case $v in ABC) echo ok;; *) echo bad;; esac
        \\echo more >> t1; wc -l < t1 | tr -d ' '
        \\for i in 1 2 3; do echo $i; done | paste -sd, -
        \\echo hi 2>&1 >/dev/null; cat /dev/null | wc -c | tr -d ' '
        \\
    , "ok\n2\n1,2,3\n0\n");
}

test "e2e: xargs batches at the command line limit of the OS (128 KiB; 32000 bytes on Windows)" {
    // 48,894 bytes of numbers: one command on unix, two on Windows
    const want: []const u8 = if (@import("builtin").os.tag == .windows) "2\n" else "1\n";
    try check("seq 1 10000 | xargs echo | wc -l | tr -d ' '", want);
    // a larger -s is cut to the limit (with a warning on stderr), so -s 1000000 batches like the default
    try check("seq 1 10000 | xargs -s 1000000 echo 2>/dev/null | wc -l | tr -d ' '", want);
    // whatever the limit, no argument is lost or split
    try check("seq 1 10000 | xargs echo | tr ' ' '\\n' | wc -l | tr -d ' '", "10000\n");
}
