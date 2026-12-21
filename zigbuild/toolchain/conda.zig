//! The toolchain build's conda-meta reader and SOURCES writer
//! (feat-standalone-toolchain point 3, B30): which conda package each file
//! a group directory copies from the env comes from, found by its path in
//! the records (CRITIQUE.md C23: by path, never by a guessed package
//! name), and the SOURCES text that says so. No I/O here: build.zig beside
//! this file reads conda-meta and installs the files, and
//! `zig build --build-file zigbuild/toolchain/build.zig test` (pixi run
//! toolchain-test) runs the tests below on fixture records.
const std = @import("std");
const mem = std.mem;

/// A record of the env's conda-meta/, `<name>-<version>-<build>.json`, as
/// pixi (rattler) and rattler-build write it: the fields SOURCES and
/// LICENSES need. Every other field is ignored.
pub const Record = struct {
    name: []const u8,
    version: []const u8,
    build: []const u8,
    url: []const u8 = "",
    /// The package archive's.
    sha256: []const u8 = "",
    license: []const u8 = "",
    /// The package's directory in the package cache, whose info/licenses/
    /// LICENSES copies. A path of this machine: never written to SOURCES.
    extracted_package_dir: []const u8 = "",
    /// Every path the package installed, relative to the env.
    files: []const []const u8 = &.{},
    /// The packages it needs, each a match spec (`zig-zlib >=1.3.1,<1.4.0a0`).
    depends: []const []const u8 = &.{},
    paths_data: PathsData = .{},
    /// Not conda-meta's: read from the package cache by build.zig
    /// (readUpstream), for SOURCES.
    upstream: ?Upstream = null,

    pub const PathsData = struct {
        paths: []const Path = &.{},
    };

    /// One file of the package (its info/paths.json entry).
    pub const Path = struct {
        _path: []const u8,
        /// The file's, as the package has it.
        sha256: ?[]const u8 = null,
        /// Set when conda rewrites the file at install, replacing the build
        /// prefix with the env's: the env's file is then not the package's.
        prefix_placeholder: ?[]const u8 = null,
        /// What the entry is: `hardlink` (a regular file), `softlink` or
        /// `directory`. Only `under` reads it (PHASE6 open point A).
        path_type: []const u8 = "",
    };
};

/// Where a package's program comes from and the recipe that built it, as
/// the package cache has them (the package's info/): its recipe's sources
/// and the feedstock, the repository and commit of that recipe, whose
/// patches the sources take.
pub const Upstream = struct {
    sources: []const Source = &.{},
    /// about.json's extra.remote_url and extra.sha.
    feedstock: []const u8 = "",
    commit: []const u8 = "",
    /// Set when LICENSES/ holds texts r-zig took from this source archive,
    /// not the package's info/licenses/: a package that ships none, libgcc,
    /// libstdcxx, libfreetype6 or libstdcxx-devel (an m2 one until build
    /// 14; zigbuild/toolchain/licenses/; PHASE7 open point E a, PHASE8
    /// open point H a).
    licenses_from: ?[]const u8 = null,
};

/// One source of a recipe: a URL (the first of its mirrors) and its
/// checksum, or a git repository and its revision.
pub const Source = struct {
    url: []const u8 = "",
    sha256: []const u8 = "",
    md5: []const u8 = "",
    git: []const u8 = "",
    rev: []const u8 = "",
};

/// The feedstock of a package's info/about.json. `arena` owns the result.
pub fn parseAbout(arena: mem.Allocator, json: []const u8) !Upstream {
    const About = struct {
        extra: ?struct {
            remote_url: ?[]const u8 = null,
            sha: ?[]const u8 = null,
        } = null,
    };
    const a = try std.json.parseFromSliceLeaky(About, arena, json, .{ .ignore_unknown_fields = true });
    const e = a.extra orelse return .{};
    return .{ .feedstock = e.remote_url orelse "", .commit = e.sha orelse "" };
}

/// The sources of a rendered recipe: the top-level block `key:` of
/// conda-build's info/recipe/meta.yaml (`source`) or rattler-build's
/// info/recipe/rendered_recipe.yaml (`finalized_sources`), one mapping or
/// a list of them. Both tools write that YAML themselves, in block style,
/// so a line scanner reads it: each entry's url (the first of a list of
/// mirrors), sha256 and md5, or git_url (git) and git_rev (rev, tag). An
/// entry with neither a url nor a repository (a path source) is left out.
pub fn recipeSources(arena: mem.Allocator, yaml: []const u8, key: []const u8) ![]const Source {
    var lines = mem.splitScalar(u8, yaml, '\n');
    while (lines.next()) |raw| {
        const l = mem.trimEnd(u8, raw, " \r");
        if (l.len == key.len + 1 and mem.startsWith(u8, l, key) and l[key.len] == ':') break;
    } else return &.{};
    var out: std.ArrayList(Source) = .empty;
    var cur: ?Source = null;
    // The column of an entry's keys, and of a list's `-`.
    var key_col: ?usize = null;
    var dash_col: ?usize = null;
    // The key whose value is the list that follows (url: its mirrors).
    var list_key: []const u8 = "";
    while (lines.next()) |raw| {
        const l = mem.trimEnd(u8, raw, " \r");
        const indent = mem.indexOfNone(u8, l, " ") orelse continue;
        if (indent == 0 and l[0] != '-') break;
        var s = l[indent..];
        if (s[0] == '-' and (s.len == 1 or s[1] == ' ')) {
            if (dash_col == null and key_col == null) dash_col = indent;
            if (dash_col == null or indent != dash_col.?) {
                if (mem.eql(u8, list_key, "url") and cur.?.url.len == 0)
                    cur.?.url = unquote(mem.trim(u8, s[1..], " "));
                continue;
            }
            if (cur) |c| try out.append(arena, c);
            cur = .{};
            s = mem.trimStart(u8, s[1..], " ");
            key_col = l.len - s.len;
            if (s.len == 0) continue;
        } else if (key_col == null) {
            key_col = indent;
            cur = .{};
        } else if (indent != key_col.?) continue;
        const colon = mem.indexOfScalar(u8, s, ':') orelse continue;
        const k = s[0..colon];
        const v = unquote(mem.trim(u8, s[colon + 1 ..], " "));
        list_key = if (v.len == 0) k else "";
        const c = &cur.?;
        if (mem.eql(u8, k, "url")) {
            c.url = v;
        } else if (mem.eql(u8, k, "sha256")) {
            c.sha256 = v;
        } else if (mem.eql(u8, k, "md5")) {
            c.md5 = v;
        } else if (mem.eql(u8, k, "git_url") or mem.eql(u8, k, "git")) {
            c.git = v;
        } else if (mem.eql(u8, k, "git_rev") or mem.eql(u8, k, "rev") or mem.eql(u8, k, "tag")) {
            c.rev = v;
        }
    }
    if (cur) |c| try out.append(arena, c);
    var n: usize = 0;
    for (out.items) |c| {
        if (c.url.len == 0 and c.git.len == 0) continue;
        out.items[n] = c;
        n += 1;
    }
    return out.items[0..n];
}

fn unquote(v: []const u8) []const u8 {
    if (v.len >= 2 and (v[0] == '\'' or v[0] == '"') and v[v.len - 1] == v[0]) return v[1 .. v.len - 1];
    return v;
}

/// A conda-meta record from its JSON. `arena` owns the result.
pub fn parse(arena: mem.Allocator, json: []const u8) !Record {
    return std.json.parseFromSliceLeaky(Record, arena, json, .{ .ignore_unknown_fields = true });
}

/// The package name of a `depends` entry: the match spec's first word.
pub fn dependName(spec: []const u8) []const u8 {
    const s = mem.trim(u8, spec, " ");
    return s[0 .. mem.indexOfAny(u8, s, " =<>!~") orelse s.len];
}

test "dependName: the match spec's first word" {
    try std.testing.expectEqualStrings("zig-zlib", dependName("zig-zlib >=1.3.1,<1.4.0a0"));
    try std.testing.expectEqualStrings("zig-libuv", dependName("zig-libuv"));
    try std.testing.expectEqualStrings("__glibc", dependName(" __glibc>=2.17"));
}

/// Paths as conda-meta writes them, with `/` (a Windows record may use
/// `\`): equal when they are equal with every `\` read as `/`.
fn samePath(a: []const u8, b: []const u8) bool {
    if (a.len != b.len) return false;
    for (a, b) |x, y| {
        if ((if (x == '\\') '/' else x) != (if (y == '\\') '/' else y)) return false;
    }
    return true;
}

/// The record whose `files` lists `path` (relative to the env), if any.
pub fn owner(records: []const Record, path: []const u8) ?*const Record {
    for (records) |*r| {
        for (r.files) |f| {
            if (samePath(f, path)) return r;
        }
    }
    return null;
}

/// The regular files (`hardlink` entries) of `package`'s record whose path
/// starts with `dir` (relative to the env, `/`-separated, ending in `/`),
/// with every `\` read as `/`, in byte order: a directory a group copies
/// file by file as its package has it (flang/'s modules and runtime, B9 a;
/// PHASE6 open point A). A softlink entry, such as linux's
/// `x86_64-unknown-linux-gnu` twin of the module directory, is not one, so
/// it stays out with no rule. None (no such record, or nothing under `dir`)
/// is an empty list: the caller says why that stops its build. `arena`
/// owns the result.
pub fn under(arena: mem.Allocator, records: []const Record, package: []const u8, dir: []const u8) ![]const []const u8 {
    var out: std.ArrayList([]const u8) = .empty;
    for (records) |r| {
        if (!mem.eql(u8, r.name, package)) continue;
        for (r.paths_data.paths) |p| {
            if (!mem.eql(u8, p.path_type, "hardlink")) continue;
            const path = try mem.replaceOwned(u8, arena, p._path, "\\", "/");
            if (mem.startsWith(u8, path, dir)) try out.append(arena, path);
        }
    }
    mem.sort([]const u8, out.items, {}, lessThan);
    return out.items;
}

fn lessThan(_: void, a: []const u8, b: []const u8) bool {
    return mem.lessThan(u8, a, b);
}

/// A file's path in a group directory: its path in the env less `strip`
/// when it starts with it: win-64's leading `Library/`, so that flang/ has
/// one layout on every OS (PHASE6 open point A), or `Library/usr/`, which
/// made the m2 packages' usr/bin/ usr/'s bin/ until build 14 (PHASE7 open
/// point C a; the build tools are built from source since build 15).
pub fn inDir(path: []const u8, strip: []const u8) []const u8 {
    return if (mem.startsWith(u8, path, strip)) path[strip.len..] else path;
}

/// One file a group directory, or the R tree, copies from the env, as
/// SOURCES records it.
pub const Copy = struct {
    record: *const Record,
    /// Its path in the package, which is its path in the env.
    from: []const u8,
    /// Its path in the directory (the R tree's records: in the tree).
    to: []const u8,
    /// The package's sha256 of it. A group's copy has it: no prefix
    /// placeholder, so conda installed it unchanged.
    sha256: []const u8,
    /// Set when the copy is not the package's file (the R tree's records,
    /// PHASE8 open point B a): what changed it, and the copy's sha256.
    changed: ?Changed = null,
    /// No copy: a static archive of the package (a zig-libs one) linked
    /// into the R binary `to` (the R tree's records, wave 17 F8), written
    /// as a `linked:` line.
    linked: bool = false,
    /// With `linked`: `from` is a package another package's program was
    /// linked from, not a file in the env (zig-cmake's LINKED list, libs
    /// D317), written `linked: <from> <version> <build> -> <to>`; sha256
    /// is unused.
    package: ?Package = null,
};

pub const Package = struct {
    version: []const u8,
    build: []const u8,
};

pub const Changed = struct {
    how: []const u8,
    sha256: []const u8,
};

pub const Error = error{
    /// No record lists the file: it is not a conda package's.
    NoOwner,
    /// Two records list it (a clobber): which one installed it is unknown.
    TwoOwners,
    /// Its record lists it in `files` but has no paths_data entry for it.
    NotInPathsData,
    /// Its paths_data entry has no sha256.
    NoSha256,
    /// conda rewrote it at install (a prefix placeholder): the env's file
    /// names the env and is not the package's.
    PrefixPlaceholder,
};

/// The file `from` (relative to the env) copied as `to`: its owner, found
/// by path, and its sha256 from the owner's paths_data.
pub fn find(records: []const Record, from: []const u8, to: []const u8) Error!Copy {
    const f = try findInEnv(records, from, to);
    if (f.rewritten) return error.PrefixPlaceholder;
    return f.copy;
}

/// What findInEnv found: the copy, and whether conda rewrote the env's
/// file at install (a prefix placeholder), so that it is not the
/// package's.
pub const Found = struct {
    copy: Copy,
    rewritten: bool,
};

/// As find, for the R tree's records, which also cover files conda
/// rewrote at install (vendored libraries, fonts.conf): the caller says
/// how the copy differs (Copy.changed).
pub fn findInEnv(records: []const Record, from: []const u8, to: []const u8) Error!Found {
    const r = owner(records, from) orelse return error.NoOwner;
    for (records) |*o| {
        if (o == r) continue;
        for (o.files) |f| {
            if (samePath(f, from)) return error.TwoOwners;
        }
    }
    for (r.paths_data.paths) |p| {
        if (!samePath(p._path, from)) continue;
        return .{
            .copy = .{ .record = r, .from = from, .to = to, .sha256 = p.sha256 orelse return error.NoSha256 },
            .rewritten = p.prefix_placeholder != null,
        };
    }
    return error.NotInPathsData;
}

fn copyLess(_: void, a: Copy, b: Copy) bool {
    return switch (mem.order(u8, a.record.name, b.record.name)) {
        .lt => true,
        .gt => false,
        // a block's file: lines, then its linked: lines, each by the
        // path here, then by the path in the package
        .eq => if (a.linked != b.linked) !a.linked else switch (mem.order(u8, a.to, b.to)) {
            .lt => true,
            .gt => false,
            .eq => mem.lessThan(u8, a.from, b.from),
        },
    };
}

/// SOURCES, plain text: one block per package (by name), its fields, then
/// where its program comes from (its upstream, when read): a `source:`
/// line per source of its recipe, the URL and `sha256:`/`md5:` checksum
/// or the repository and `rev:` (empty when the recipe pins no revision),
/// a `feedstock:` line, the recipe's repository and commit (`unknown`
/// when the package has none), and a
/// `licenses: from` line when LICENSES/ holds texts from that archive and
/// not the package's (Upstream.licenses_from); then a
/// `file:` line per copy (by its path here), the path in the package, the
/// path here (relative to the directory SOURCES is in; the R tree's: to
/// its top) and the package's sha256 of it, followed, when the copy is not
/// the package's file, by a `changed:` line, how, then the copy's sha256
/// last; then a `linked:` line per static archive of the package linked
/// into one of the R tree's binaries (Copy.linked: the archive's path in
/// the package, the binary's path here and the package's sha256 of the
/// archive), by the binary; a blank line between blocks. verify-toolchain.sh and
/// verify-tree.sh read the `file:` lines as five space-separated fields,
/// so a path with a blank is refused.
pub fn writeSources(gpa: mem.Allocator, w: *std.Io.Writer, copies: []const Copy) !void {
    const sorted = try gpa.dupe(Copy, copies);
    defer gpa.free(sorted);
    std.mem.sort(Copy, sorted, {}, copyLess);
    var last: ?*const Record = null;
    for (sorted) |c| {
        if (mem.indexOfAny(u8, c.from, " \t\r\n") != null or mem.indexOfAny(u8, c.to, " \t\r\n") != null)
            return error.BlankInPath;
        if (last != c.record) {
            if (last != null) try w.writeByte('\n');
            try writeRecord(w, c.record);
            last = c.record;
        }
        if (c.package) |pk| {
            if (!c.linked) return error.PackageNotLinked;
            if (mem.indexOfAny(u8, pk.version, " \t\r\n") != null or mem.indexOfAny(u8, pk.build, " \t\r\n") != null)
                return error.BlankInPath;
            try w.print("linked: {s} {s} {s} -> {s}\n", .{ c.from, pk.version, pk.build, c.to });
        } else try w.print("{s}: {s} -> {s} {s}\n", .{ if (c.linked) "linked" else "file", c.from, c.to, c.sha256 });
        if (c.changed) |ch| {
            if (mem.indexOfAny(u8, ch.how, "\r\n") != null) return error.NewlineInHow;
            try w.print("changed: {s} {s}\n", .{ ch.how, ch.sha256 });
        }
    }
}

/// A block's lines before its `file:` lines: the package's fields and its
/// upstream. A block with no `file:` line is one the R tree writes for what
/// built its binaries and is no file of it (r-zig and zig; the toolchain
/// build's installBase, b15 W11), after writeSources' blocks.
pub fn writeRecord(w: *std.Io.Writer, r: *const Record) !void {
    try w.print("package: {s}\nversion: {s}\nbuild: {s}\nurl: {s}\nsha256: {s}\nlicense: {s}\n", .{ r.name, r.version, r.build, r.url, r.sha256, r.license });
    if (r.upstream) |u| try writeUpstream(w, u);
}

/// The sources whose URL names the file `file`, or all of them when none
/// does: the R tree's zig block names zig's release tarball, where lib/'s
/// runtime pieces come from, and not the bootstrap zig conda-forge's
/// recipe also fetches (b15 W11).
pub fn sourcesNamed(arena: mem.Allocator, sources: []const Source, file: []const u8) ![]const Source {
    var out: std.ArrayList(Source) = .empty;
    for (sources) |s| {
        const name = s.url[if (mem.lastIndexOfScalar(u8, s.url, '/')) |i| i + 1 else 0..];
        if (s.url.len > 0 and mem.eql(u8, name, file)) try out.append(arena, s);
    }
    return if (out.items.len == 0) sources else out.toOwnedSlice(arena);
}

fn writeUpstream(w: *std.Io.Writer, u: Upstream) !void {
    for (u.sources) |s| {
        if (s.url.len > 0) {
            try w.print("source: {s}", .{s.url});
            if (s.sha256.len > 0) {
                try w.print(" sha256:{s}", .{s.sha256});
            } else if (s.md5.len > 0) {
                try w.print(" md5:{s}", .{s.md5});
            }
        } else {
            // `rev:` even when empty (a recipe that pins only a branch), so
            // that readSources reads a repository back, never a file URL
            try w.print("source: {s} rev:{s}", .{ s.git, s.rev });
        }
        try w.writeByte('\n');
    }
    if (u.sources.len == 0) try w.writeAll("source: unknown (the package's recipe lists none)\n");
    if (u.feedstock.len == 0) {
        try w.writeAll("feedstock: unknown (the package's about.json names none)\n");
    } else {
        try w.print("feedstock: {s}{s}{s}\n", .{ u.feedstock, if (u.commit.len == 0) "" else " ", u.commit });
    }
    if (u.licenses_from) |url| try w.print("licenses: from {s}\n", .{url});
}

/// SOURCES read back: writeSources' inverse for what mirror.zig needs
/// (b15-release SR4), each package block as a Record with its upstream:
/// the fields, each `source:` line (a URL with its sha256: or md5:, a
/// repository with its rev:; `unknown` gives none), the `feedstock:`
/// line (`unknown` gives none; the second word, a commit or for r-zig's
/// own builds a path in this repository, is `commit`) and `licenses:
/// from`. The `file:`, `changed:` and `linked:` lines are left out, and so is a
/// block that starts with a `written:` note instead of a package (etc/'s
/// fstab, which r-zig's build writes). Any other line is an error: the
/// format changed. `arena` owns the result.
pub fn readSources(arena: mem.Allocator, text: []const u8) ![]const Record {
    var out: std.ArrayList(Record) = .empty;
    var cur: ?Record = null;
    var sources: std.ArrayList(Source) = .empty;
    var up: Upstream = .{};
    var noted = false;
    var lines = mem.splitScalar(u8, text, '\n');
    while (true) {
        const raw = lines.next();
        const l = if (raw) |r| mem.trimEnd(u8, r, " \r") else "";
        if (l.len == 0) {
            if (cur) |*r| {
                up.sources = try sources.toOwnedSlice(arena);
                r.upstream = up;
                try out.append(arena, r.*);
            }
            cur = null;
            sources = .empty;
            up = .{};
            noted = false;
            if (raw == null) break;
            continue;
        }
        // `key: value`, or `key:` where the writer wrote an empty field
        // (r-zig's blocks have no sha256), its blank trimmed above
        const colon = mem.indexOf(u8, l, ": ") orelse
            if (mem.endsWith(u8, l, ":")) l.len - 1 else return error.BadSourcesLine;
        const key = l[0..colon];
        const val = if (colon + 2 <= l.len) l[colon + 2 ..] else "";
        if (mem.eql(u8, key, "package")) {
            if (cur != null or noted) return error.BadSourcesLine;
            cur = .{ .name = val, .version = "", .build = "" };
            continue;
        }
        const r = if (cur) |*c| c else {
            if (mem.eql(u8, key, "written")) {
                noted = true;
            } else if (!noted or !(mem.eql(u8, key, "file") or mem.eql(u8, key, "changed") or mem.eql(u8, key, "linked"))) {
                return error.BadSourcesLine;
            }
            continue;
        };
        if (mem.eql(u8, key, "version")) {
            r.version = val;
        } else if (mem.eql(u8, key, "build")) {
            r.build = val;
        } else if (mem.eql(u8, key, "url")) {
            r.url = val;
        } else if (mem.eql(u8, key, "sha256")) {
            r.sha256 = val;
        } else if (mem.eql(u8, key, "license")) {
            r.license = val;
        } else if (mem.eql(u8, key, "source")) {
            if (mem.startsWith(u8, val, "unknown")) continue;
            var words = mem.tokenizeScalar(u8, val, ' ');
            const first = words.next() orelse return error.BadSourcesLine;
            var s: Source = .{ .url = first };
            if (words.next()) |w| {
                if (mem.startsWith(u8, w, "sha256:")) {
                    s.sha256 = w["sha256:".len..];
                } else if (mem.startsWith(u8, w, "md5:")) {
                    s.md5 = w["md5:".len..];
                } else if (mem.startsWith(u8, w, "rev:")) {
                    s = .{ .git = first, .rev = w["rev:".len..] };
                } else return error.BadSourcesLine;
            }
            if (words.next() != null) return error.BadSourcesLine;
            try sources.append(arena, s);
        } else if (mem.eql(u8, key, "feedstock")) {
            if (mem.startsWith(u8, val, "unknown")) continue;
            var words = mem.tokenizeScalar(u8, val, ' ');
            up.feedstock = words.next() orelse return error.BadSourcesLine;
            up.commit = words.rest();
        } else if (mem.eql(u8, key, "licenses")) {
            if (!mem.startsWith(u8, val, "from ")) return error.BadSourcesLine;
            up.licenses_from = val["from ".len..];
        } else if (!mem.eql(u8, key, "file") and !mem.eql(u8, key, "changed") and !mem.eql(u8, key, "linked")) {
            return error.BadSourcesLine;
        }
    }
    return out.toOwnedSlice(arena);
}

// --- tests: fixture records, as pixi writes them (fields trimmed) -------

const make_json =
    \\{
    \\  "arch": "x86_64", "build": "hb03c661_3", "build_number": 3,
    \\  "depends": ["__glibc >=2.17,<3.0.a0", "libgcc >=14"],
    \\  "extracted_package_dir": "/home/u/.cache/rattler/cache/pkgs/make-4.4.1-hb03c661_3",
    \\  "files": ["bin/make", "include/gnumake.h", "share/info/make.info"],
    \\  "fn": "make-4.4.1-hb03c661_3.conda", "license": "GPL-3.0-or-later",
    \\  "link": {"source": "/home/u/.cache/rattler/cache/pkgs/make-4.4.1-hb03c661_3", "type": 1},
    \\  "name": "make",
    \\  "paths_data": {"paths_version": 1, "paths": [
    \\    {"_path": "bin/make", "path_type": "hardlink", "sha256": "8a9d", "size_in_bytes": 313656},
    \\    {"_path": "include/gnumake.h", "path_type": "hardlink", "sha256": "3e38", "size_in_bytes": 2913}
    \\  ]},
    \\  "sha256": "4c65", "url": "https://conda.anaconda.org/conda-forge/linux-64/make-4.4.1-hb03c661_3.conda",
    \\  "version": "4.4.1"
    \\}
;

const openmp_json =
    \\{
    \\  "build": "h7148c6a_0", "name": "llvm-openmp", "version": "23.1.2",
    \\  "license": "Apache-2.0 WITH LLVM-exception", "sha256": "2926",
    \\  "url": "https://conda.anaconda.org/conda-forge/linux-64/llvm-openmp-23.1.2-h7148c6a_0.conda",
    \\  "files": ["include\\omp.h", "include/ompx.h", "lib/libomp.so"],
    \\  "paths_data": {"paths": [
    \\    {"_path": "include/omp.h", "sha256": "4066"},
    \\    {"_path": "include/ompx.h", "sha256": "615f"},
    \\    {"_path": "lib/libomp.so", "file_mode": "binary", "prefix_placeholder": "/opt/conda-bld/placehold", "sha256": "aaaa"}
    \\  ]}
    \\}
;

fn fixtures(arena: mem.Allocator) ![2]Record {
    return .{ try parse(arena, make_json), try parse(arena, openmp_json) };
}

test "a record: the fields SOURCES and LICENSES need, the rest ignored" {
    var a = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer a.deinit();
    const r = try parse(a.allocator(), make_json);
    try std.testing.expectEqualStrings("make", r.name);
    try std.testing.expectEqualStrings("hb03c661_3", r.build);
    try std.testing.expectEqualStrings("/home/u/.cache/rattler/cache/pkgs/make-4.4.1-hb03c661_3", r.extracted_package_dir);
    try std.testing.expectEqual(@as(usize, 3), r.files.len);
    try std.testing.expectEqual(@as(usize, 2), r.paths_data.paths.len);
    try std.testing.expectEqualStrings("8a9d", r.paths_data.paths[0].sha256.?);
    // a record without paths_data, licence or url parses (and finds nothing)
    const bare = try parse(a.allocator(), "{\"name\": \"x\", \"version\": \"1\", \"build\": \"0\", \"files\": [\"bin/x\"]}");
    try std.testing.expectEqual(@as(usize, 0), bare.paths_data.paths.len);
    try std.testing.expectError(error.NotInPathsData, find(&.{bare}, "bin/x", "bin/x"));
}

test "find: the owner by path, the sha256 from its paths_data" {
    var a = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer a.deinit();
    const rs = try fixtures(a.allocator());
    const c = try find(&rs, "bin/make", "bin/make");
    try std.testing.expectEqualStrings("make", c.record.name);
    try std.testing.expectEqualStrings("8a9d", c.sha256);
    // a Windows record's `\` matches the `/` asked for
    const h = try find(&rs, "include/omp.h", "include/omp.h");
    try std.testing.expectEqualStrings("llvm-openmp", h.record.name);
    try std.testing.expectEqualStrings("4066", h.sha256);
}

test "find: a file in no record, one missing from paths_data, a prefix placeholder" {
    var a = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer a.deinit();
    const rs = try fixtures(a.allocator());
    try std.testing.expectError(error.NoOwner, find(&rs, "bin/gmake", "bin/make"));
    try std.testing.expectEqual(@as(?*const Record, null), owner(&rs, "bin/gmake"));
    try std.testing.expectError(error.NotInPathsData, find(&rs, "share/info/make.info", "x"));
    try std.testing.expectError(error.PrefixPlaceholder, find(&rs, "lib/libomp.so", "lib/libomp.so"));
}

test "findInEnv: a prefix placeholder found, and said so; SOURCES' changed: line" {
    var a = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer a.deinit();
    const rs = try fixtures(a.allocator());
    const f = try findInEnv(&rs, "lib/libomp.so", "lib/libomp.so");
    try std.testing.expect(f.rewritten);
    try std.testing.expectEqualStrings("aaaa", f.copy.sha256);
    try std.testing.expect(!(try findInEnv(&rs, "bin/make", "bin/make")).rewritten);
    try std.testing.expectError(error.NoOwner, findInEnv(&rs, "bin/gmake", "bin/make"));
    var c = f.copy;
    c.changed = .{ .how = "conda's prefix at install; strip --strip-debug (build.zig's vendor step)", .sha256 = "bbbb" };
    var aw: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer aw.deinit();
    try writeSources(std.testing.allocator, &aw.writer, &.{c});
    try std.testing.expect(mem.endsWith(u8, aw.written(),
        \\file: lib/libomp.so -> lib/libomp.so aaaa
        \\changed: conda's prefix at install; strip --strip-debug (build.zig's vendor step) bbbb
        \\
    ));
}

test "SOURCES: one block per package by name, its upstream, its files by their path here" {
    var a = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer a.deinit();
    var rs = try fixtures(a.allocator());
    rs[0].upstream = .{
        .sources = &.{.{ .url = "https://ftp.gnu.org/gnu/make/make-4.4.1.tar.gz", .sha256 = "dd16" }},
        .feedstock = "https://github.com/conda-forge/make-feedstock",
        .commit = "1060",
    };
    rs[1].upstream = .{};
    const copies = [_]Copy{
        try find(&rs, "include/ompx.h", "include/ompx.h"),
        try find(&rs, "bin/make", "bin/make"),
        try find(&rs, "include/omp.h", "include/omp.h"),
    };
    var aw: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer aw.deinit();
    try writeSources(std.testing.allocator, &aw.writer, &copies);
    try std.testing.expectEqualStrings(
        \\package: llvm-openmp
        \\version: 23.1.2
        \\build: h7148c6a_0
        \\url: https://conda.anaconda.org/conda-forge/linux-64/llvm-openmp-23.1.2-h7148c6a_0.conda
        \\sha256: 2926
        \\license: Apache-2.0 WITH LLVM-exception
        \\source: unknown (the package's recipe lists none)
        \\feedstock: unknown (the package's about.json names none)
        \\file: include/omp.h -> include/omp.h 4066
        \\file: include/ompx.h -> include/ompx.h 615f
        \\
        \\package: make
        \\version: 4.4.1
        \\build: hb03c661_3
        \\url: https://conda.anaconda.org/conda-forge/linux-64/make-4.4.1-hb03c661_3.conda
        \\sha256: 4c65
        \\license: GPL-3.0-or-later
        \\source: https://ftp.gnu.org/gnu/make/make-4.4.1.tar.gz sha256:dd16
        \\feedstock: https://github.com/conda-forge/make-feedstock 1060
        \\file: bin/make -> bin/make 8a9d
        \\
    , aw.written());
    // no path of this machine: extracted_package_dir is not written
    try std.testing.expect(mem.indexOf(u8, aw.written(), "/home/u") == null);
}

test "SOURCES: each kind of source, the first mirror" {
    const u: Upstream = .{ .sources = &.{
        .{ .url = "https://a/x.tar.gz", .md5 = "9e10" },
        .{ .git = "https://github.com/o/r.git", .rev = "v1.2" },
        .{ .url = "https://a/y.zip" },
        .{ .git = "https://github.com/o/b.git" },
    }, .feedstock = "https://github.com/conda-forge/x-feedstock" };
    var aw: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer aw.deinit();
    try writeUpstream(&aw.writer, u);
    try std.testing.expectEqualStrings(
        \\source: https://a/x.tar.gz md5:9e10
        \\source: https://github.com/o/r.git rev:v1.2
        \\source: https://a/y.zip
        \\source: https://github.com/o/b.git rev:
        \\feedstock: https://github.com/conda-forge/x-feedstock
        \\
    , aw.written());
}

// The recipe shapes of the package cache, trimmed: conda-build's
// meta.yaml (make 4.4.1, a mapping; binutils and gcc, lists, url mirrors,
// patches before the url) and rattler-build's rendered_recipe.yaml
// (adwaita-icon-theme 51.0's finalized_sources, at column 0; libglib
// 2.90.0's finalized_cache_sources).
test "recipe sources: a mapping, lists with mirrors and patches, column 0, git" {
    var a = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer a.deinit();
    const arena = a.allocator();
    const make =
        \\package:
        \\  name: make
        \\source:
        \\  url: https://ftp.gnu.org/gnu/make/make-4.4.1.tar.gz
        \\  sha256: dd16fb1d
        \\build:
        \\  number: '3'
    ;
    var s = try recipeSources(arena, make, "source");
    try std.testing.expectEqual(@as(usize, 1), s.len);
    try std.testing.expectEqualStrings("https://ftp.gnu.org/gnu/make/make-4.4.1.tar.gz", s[0].url);
    try std.testing.expectEqualStrings("dd16fb1d", s[0].sha256);

    const gcc =
        \\source:
        \\  - patches:
        \\      - patches/0001-fallback-sysroot.diff
        \\    sha256: 324ed40a
        \\    url:
        \\      - https://ftp.gnu.org/gnu/binutils/binutils-2.46.1.tar.bz2
        \\      - https://mirrors.ocf.berkeley.edu/gnu/binutils/binutils-2.46.1.tar.bz2
        \\  - url: 'https://github.com/madler/zlib/releases/download/v1.3.1/zlib-1.3.1.tar.gz'
        \\    sha256: 9a93b2b7
        \\    folder: zlib2
        \\  - git_url: https://github.com/o/r.git
        \\    git_rev: v1.2
        \\  - path: ../src
        \\requirements:
        \\  build:
        \\    - url: not-a-source
    ;
    s = try recipeSources(arena, gcc, "source");
    try std.testing.expectEqual(@as(usize, 3), s.len);
    try std.testing.expectEqualStrings("https://ftp.gnu.org/gnu/binutils/binutils-2.46.1.tar.bz2", s[0].url);
    try std.testing.expectEqualStrings("324ed40a", s[0].sha256);
    try std.testing.expectEqualStrings("https://github.com/madler/zlib/releases/download/v1.3.1/zlib-1.3.1.tar.gz", s[1].url);
    try std.testing.expectEqualStrings("9a93b2b7", s[1].sha256);
    try std.testing.expectEqualStrings("https://github.com/o/r.git", s[2].git);
    try std.testing.expectEqualStrings("v1.2", s[2].rev);

    const rattler =
        \\recipe:
        \\  source:
        \\  - url: https://download.gnome.org/sources/adwaita-icon-theme/51/adwaita-icon-theme-51.0.tar.xz
        \\    sha256: ba561cf3
        \\finalized_sources:
        \\- url:
        \\  - https://download.gnome.org/sources/adwaita-icon-theme/51/adwaita-icon-theme-51.0.tar.xz
        \\  - https://mirror/adwaita-icon-theme-51.0.tar.xz
        \\  sha256: ba561cf3
        \\- git: https://github.com/o/r.git
        \\  rev: 0a1b2c
        \\system_tools:
        \\  rattler-build: 0.76.1
    ;
    s = try recipeSources(arena, rattler, "finalized_sources");
    try std.testing.expectEqual(@as(usize, 2), s.len);
    try std.testing.expectEqualStrings("https://download.gnome.org/sources/adwaita-icon-theme/51/adwaita-icon-theme-51.0.tar.xz", s[0].url);
    try std.testing.expectEqualStrings("ba561cf3", s[0].sha256);
    try std.testing.expectEqualStrings("https://github.com/o/r.git", s[1].git);
    try std.testing.expectEqualStrings("0a1b2c", s[1].rev);

    // no block, an empty one
    try std.testing.expectEqual(@as(usize, 0), (try recipeSources(arena, make, "finalized_sources")).len);
    try std.testing.expectEqual(@as(usize, 0), (try recipeSources(arena, "finalized_sources: null\nsystem_tools:\n", "finalized_sources")).len);

    // an output of a staging output (libglib 2.90.0, win-64): its sources
    // are the staging output's, finalized_sources is empty
    const staged =
        \\finalized_sources: []
        \\finalized_cache_dependencies:
        \\  build: []
        \\finalized_cache_sources:
        \\- url: https://download.gnome.org/sources/glib/2.90/glib-2.90.0.tar.xz
        \\  sha256: 17d15cac
        \\  patches:
        \\  - patches/0001-Remove-hard-coded-paths.patch
        \\system_tools:
        \\  rattler-build: 0.62.0
    ;
    try std.testing.expectEqual(@as(usize, 0), (try recipeSources(arena, staged, "finalized_sources")).len);
    s = try recipeSources(arena, staged, "finalized_cache_sources");
    try std.testing.expectEqual(@as(usize, 1), s.len);
    try std.testing.expectEqualStrings("https://download.gnome.org/sources/glib/2.90/glib-2.90.0.tar.xz", s[0].url);
    try std.testing.expectEqualStrings("17d15cac", s[0].sha256);
}

test "about.json: the feedstock and its commit, or none" {
    var a = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer a.deinit();
    const u = try parseAbout(a.allocator(),
        \\{"home": "https://www.gnu.org/software/make/", "extra": {"final": true,
        \\ "remote_url": "https://github.com/conda-forge/make-feedstock", "sha": "1060ed0e"}}
    );
    try std.testing.expectEqualStrings("https://github.com/conda-forge/make-feedstock", u.feedstock);
    try std.testing.expectEqualStrings("1060ed0e", u.commit);
    const none = try parseAbout(a.allocator(), "{\"home\": \"x\"}");
    try std.testing.expectEqualStrings("", none.feedstock);
    const nulls = try parseAbout(a.allocator(), "{\"extra\": {\"remote_url\": null}}");
    try std.testing.expectEqualStrings("", nulls.feedstock);
}

test "SOURCES: a path with a blank is refused" {
    var a = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer a.deinit();
    const rs = try fixtures(a.allocator());
    const c = try find(&rs, "bin/make", "bin/g make");
    var aw: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer aw.deinit();
    try std.testing.expectError(error.BlankInPath, writeSources(std.testing.allocator, &aw.writer, &.{c}));
}

// flang-rt-zig's record, trimmed to the shapes `under` meets (linux-64's
// `_10`: the module directory, its softlinked twin, the runtime, the
// lib/ softlink; a compiler-rt object elsewhere), and win-64's with
// conda-meta's `\` and both module directories.
const flang_rt_json =
    \\{
    \\  "build": "zig_3054d59_10", "name": "flang-rt-zig", "version": "23.1.1",
    \\  "files": ["lib/clang/23/finclude/flang/x86_64-conda-linux-gnu/omp_lib.mod",
    \\    "lib/clang/23/finclude/flang/x86_64-conda-linux-gnu/iso_c_binding.mod",
    \\    "lib/clang/23/finclude/flang/x86_64-unknown-linux-gnu",
    \\    "lib/clang/23/lib/x86_64-unknown-linux-gnu/libflang_rt.runtime.a",
    \\    "lib/clang/23/lib/x86_64-unknown-linux-gnu/clang_rt.crtbegin.o",
    \\    "lib/libflang_rt.runtime.a"],
    \\  "paths_data": {"paths": [
    \\    {"_path": "lib/clang/23/finclude/flang/x86_64-conda-linux-gnu/omp_lib.mod", "path_type": "hardlink", "sha256": "0b01"},
    \\    {"_path": "lib/clang/23/finclude/flang/x86_64-conda-linux-gnu/iso_c_binding.mod", "path_type": "hardlink", "sha256": "0b02"},
    \\    {"_path": "lib/clang/23/finclude/flang/x86_64-unknown-linux-gnu", "path_type": "softlink", "sha256": "0b03"},
    \\    {"_path": "lib/clang/23/lib/x86_64-unknown-linux-gnu/libflang_rt.runtime.a", "path_type": "hardlink", "sha256": "0b04"},
    \\    {"_path": "lib/clang/23/lib/x86_64-unknown-linux-gnu/clang_rt.crtbegin.o", "path_type": "hardlink", "sha256": "0b05"},
    \\    {"_path": "lib/libflang_rt.runtime.a", "path_type": "softlink", "sha256": "0b04"}
    \\  ]}
    \\}
;

const flang_rt_win_json =
    \\{
    \\  "build": "zig_3054d59_10", "name": "flang-rt-zig", "version": "23.1.1",
    \\  "files": ["Library\\lib\\clang\\23\\finclude\\flang\\x86_64-w64-windows-gnu\\iso_c_binding.mod",
    \\    "Library\\lib\\clang\\23\\finclude\\flang\\x86_64-w64-mingw32\\iso_c_binding.mod",
    \\    "Library\\lib\\clang\\23\\lib\\x86_64-w64-windows-gnu\\libflang_rt.runtime.a"],
    \\  "paths_data": {"paths": [
    \\    {"_path": "Library\\lib\\clang\\23\\finclude\\flang\\x86_64-w64-windows-gnu\\iso_c_binding.mod", "path_type": "hardlink", "sha256": "0c01"},
    \\    {"_path": "Library\\lib\\clang\\23\\finclude\\flang\\x86_64-w64-mingw32\\iso_c_binding.mod", "path_type": "hardlink", "sha256": "0c02"},
    \\    {"_path": "Library\\lib\\clang\\23\\lib\\x86_64-w64-windows-gnu\\libflang_rt.runtime.a", "path_type": "hardlink", "sha256": "0c03"}
    \\  ]}
    \\}
;

test "under: the record's regular files under a directory, softlinks and other directories left out" {
    var a = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer a.deinit();
    const arena = a.allocator();
    const rs = [_]Record{ try parse(arena, make_json), try parse(arena, flang_rt_json) };
    const mods = try under(arena, &rs, "flang-rt-zig", "lib/clang/23/finclude/flang/");
    try std.testing.expectEqual(@as(usize, 2), mods.len);
    try std.testing.expectEqualStrings("lib/clang/23/finclude/flang/x86_64-conda-linux-gnu/iso_c_binding.mod", mods[0]);
    try std.testing.expectEqualStrings("lib/clang/23/finclude/flang/x86_64-conda-linux-gnu/omp_lib.mod", mods[1]);
    // the runtime's directory: the archive and the object, not lib/'s softlink
    const rt = try under(arena, &rs, "flang-rt-zig", "lib/clang/23/lib/");
    try std.testing.expectEqual(@as(usize, 2), rt.len);
    try std.testing.expectEqualStrings("lib/clang/23/lib/x86_64-unknown-linux-gnu/clang_rt.crtbegin.o", rt[0]);
    // each one found by `find`, with its sha256
    const c = try find(&rs, mods[0], inDir(mods[0], "Library/"));
    try std.testing.expectEqualStrings("flang-rt-zig", c.record.name);
    try std.testing.expectEqualStrings("0b02", c.sha256);
    // another package's record, or no such package: nothing
    try std.testing.expectEqual(@as(usize, 0), (try under(arena, &rs, "make", "lib/clang/23/finclude/flang/")).len);
    try std.testing.expectEqual(@as(usize, 0), (try under(arena, &rs, "flang-rt", "lib/")).len);
    // a prefix of a directory name is not that directory
    try std.testing.expectEqual(@as(usize, 0), (try under(arena, &rs, "flang-rt-zig", "lib/clang/23/finclude/fl/")).len);
}

test "under: win-64's `\\` paths read as `/`, both module directories, Library/ dropped from the path here" {
    var a = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer a.deinit();
    const arena = a.allocator();
    const rs = [_]Record{try parse(arena, flang_rt_win_json)};
    const mods = try under(arena, &rs, "flang-rt-zig", "Library/lib/clang/23/finclude/flang/");
    try std.testing.expectEqual(@as(usize, 2), mods.len);
    try std.testing.expectEqualStrings("Library/lib/clang/23/finclude/flang/x86_64-w64-mingw32/iso_c_binding.mod", mods[0]);
    try std.testing.expectEqualStrings("Library/lib/clang/23/finclude/flang/x86_64-w64-windows-gnu/iso_c_binding.mod", mods[1]);
    try std.testing.expectEqualStrings("lib/clang/23/finclude/flang/x86_64-w64-mingw32/iso_c_binding.mod", inDir(mods[0], "Library/"));
    try std.testing.expectEqualStrings("bin/make", inDir("bin/make", "Library/"));
    const c = try find(&rs, mods[1], inDir(mods[1], "Library/"));
    try std.testing.expectEqualStrings("0c01", c.sha256);
}

test "find: a tree's file a second package also lists is a clobber" {
    var a = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer a.deinit();
    const arena = a.allocator();
    // conda-forge's flang-rt beside flang-rt-zig, holding the same module
    const other = try parse(arena,
        \\{"name": "flang-rt_linux-64", "version": "23.1.3", "build": "0",
        \\ "files": ["lib/clang/23/finclude/flang/x86_64-conda-linux-gnu/iso_c_binding.mod"],
        \\ "paths_data": {"paths": [{"_path": "lib/clang/23/finclude/flang/x86_64-conda-linux-gnu/iso_c_binding.mod", "path_type": "hardlink", "sha256": "0d01"}]}}
    );
    const rs = [_]Record{ try parse(arena, flang_rt_json), other };
    const mods = try under(arena, &rs, "flang-rt-zig", "lib/clang/23/finclude/flang/");
    try std.testing.expectEqual(@as(usize, 2), mods.len);
    try std.testing.expectError(error.TwoOwners, find(&rs, mods[0], mods[0]));
    _ = try find(&rs, mods[1], mods[1]);
}

test "inDir: Library/usr/ for the m2 trees, Library/ for flang's, a path with neither" {
    try std.testing.expectEqualStrings("bin/sed.exe", inDir("Library/usr/bin/sed.exe", "Library/usr/"));
    try std.testing.expectEqualStrings("usr/bin/sed.exe", inDir("Library/usr/bin/sed.exe", "Library/"));
    try std.testing.expectEqualStrings("lib/clang/23/lib/x/libflang_rt.runtime.a", inDir("Library/lib/clang/23/lib/x/libflang_rt.runtime.a", "Library/"));
    // stripped once: a path that does not start with the prefix keeps it
    try std.testing.expectEqualStrings("Library/bin/pkg-config.exe", inDir("Library/bin/pkg-config.exe", "Library/usr/"));
    try std.testing.expectEqualStrings("bin/make", inDir("bin/make", "Library/usr/"));
}

// m2-grep's record, trimmed (win-64, `hc364b38_6`): conda-meta's `\`, the
// exe, the egrep and fgrep scripts beside it, and files outside usr/bin/.
const m2_grep_json =
    \\{
    \\  "build": "hc364b38_6", "name": "m2-grep", "version": "1!3.0.7", "license": "GPL-3.0-or-later",
    \\  "url": "https://conda.anaconda.org/conda-forge/win-64/m2-grep-1!3.0.7-hc364b38_6.conda", "sha256": "5e4c",
    \\  "files": ["Library\\usr\\bin\\egrep", "Library\\usr\\bin\\fgrep", "Library\\usr\\bin\\grep.exe",
    \\    "Library\\usr\\share\\info\\grep.info.gz", "Library\\usr\\share\\man\\man1\\grep.1.gz"],
    \\  "paths_data": {"paths": [
    \\    {"_path": "Library\\usr\\bin\\egrep", "path_type": "hardlink", "sha256": "0e01"},
    \\    {"_path": "Library\\usr\\bin\\fgrep", "path_type": "hardlink", "sha256": "0e02"},
    \\    {"_path": "Library\\usr\\bin\\grep.exe", "path_type": "hardlink", "sha256": "0e03"},
    \\    {"_path": "Library\\usr\\share\\info\\grep.info.gz", "path_type": "hardlink", "sha256": "0e04"},
    \\    {"_path": "Library\\usr\\share\\man\\man1\\grep.1.gz", "path_type": "hardlink", "sha256": "0e05"}
    \\  ]}
    \\}
;

test "under: an m2 package's usr/bin/, exes and scripts, its share/ left out" {
    var a = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer a.deinit();
    const arena = a.allocator();
    const rs = [_]Record{try parse(arena, m2_grep_json)};
    const bin = try under(arena, &rs, "m2-grep", "Library/usr/bin/");
    try std.testing.expectEqual(@as(usize, 3), bin.len);
    try std.testing.expectEqualStrings("Library/usr/bin/egrep", bin[0]);
    try std.testing.expectEqualStrings("Library/usr/bin/grep.exe", bin[2]);
    const c = try find(&rs, bin[2], inDir(bin[2], "Library/usr/"));
    try std.testing.expectEqualStrings("bin/grep.exe", c.to);
    try std.testing.expectEqualStrings("0e03", c.sha256);
}

test "SOURCES: licences taken from the source archive, beside a package's own" {
    var a = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer a.deinit();
    const arena = a.allocator();
    var rs = [_]Record{
        try parse(arena, m2_grep_json),
        try parse(arena,
            \\{"name": "pkg-config", "version": "0.29.2", "build": "hffdb5b9_1013", "license": "GPL-2.0-or-later",
            \\ "url": "https://conda.anaconda.org/conda-forge/win-64/pkg-config-0.29.2-hffdb5b9_1013.conda", "sha256": "47db",
            \\ "files": ["Library\\bin\\pkg-config.exe"],
            \\ "paths_data": {"paths": [{"_path": "Library\\bin\\pkg-config.exe", "path_type": "hardlink", "sha256": "998a"}]}}
        ),
    };
    rs[0].upstream = .{
        .sources = &.{.{ .url = "https://repo.msys2.org/msys/sources/grep-1.3.0-7.src.tar.zst", .sha256 = "acba" }},
        .feedstock = "https://github.com/conda-forge/m2-binary-packages-feedstock",
        .commit = "fc57",
        .licenses_from = "https://repo.msys2.org/msys/sources/grep-1.3.0-7.src.tar.zst",
    };
    rs[1].upstream = .{ .sources = &.{.{ .url = "https://pkgconfig.freedesktop.org/releases/pkg-config-0.29.2.tar.gz", .sha256 = "f00d" }} };
    const copies = [_]Copy{
        try find(&rs, "Library/bin/pkg-config.exe", "bin/pkg-config.exe"),
        try find(&rs, "Library/usr/bin/grep.exe", "bin/grep.exe"),
    };
    var aw: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer aw.deinit();
    try writeSources(std.testing.allocator, &aw.writer, &copies);
    try std.testing.expectEqualStrings(
        \\package: m2-grep
        \\version: 1!3.0.7
        \\build: hc364b38_6
        \\url: https://conda.anaconda.org/conda-forge/win-64/m2-grep-1!3.0.7-hc364b38_6.conda
        \\sha256: 5e4c
        \\license: GPL-3.0-or-later
        \\source: https://repo.msys2.org/msys/sources/grep-1.3.0-7.src.tar.zst sha256:acba
        \\feedstock: https://github.com/conda-forge/m2-binary-packages-feedstock fc57
        \\licenses: from https://repo.msys2.org/msys/sources/grep-1.3.0-7.src.tar.zst
        \\file: Library/usr/bin/grep.exe -> bin/grep.exe 0e03
        \\
        \\package: pkg-config
        \\version: 0.29.2
        \\build: hffdb5b9_1013
        \\url: https://conda.anaconda.org/conda-forge/win-64/pkg-config-0.29.2-hffdb5b9_1013.conda
        \\sha256: 47db
        \\license: GPL-2.0-or-later
        \\source: https://pkgconfig.freedesktop.org/releases/pkg-config-0.29.2.tar.gz sha256:f00d
        \\feedstock: unknown (the package's about.json names none)
        \\file: Library/bin/pkg-config.exe -> bin/pkg-config.exe 998a
        \\
    , aw.written());
}

fn expectSameRecord(want: Record, got: Record) !void {
    const t = std.testing;
    try t.expectEqualStrings(want.name, got.name);
    try t.expectEqualStrings(want.version, got.version);
    try t.expectEqualStrings(want.build, got.build);
    try t.expectEqualStrings(want.url, got.url);
    try t.expectEqualStrings(want.sha256, got.sha256);
    try t.expectEqualStrings(want.license, got.license);
    const u = want.upstream orelse Upstream{};
    const v = got.upstream.?;
    try t.expectEqual(u.sources.len, v.sources.len);
    for (u.sources, v.sources) |a, b| {
        try t.expectEqualStrings(a.url, b.url);
        try t.expectEqualStrings(a.sha256, b.sha256);
        try t.expectEqualStrings(a.md5, b.md5);
        try t.expectEqualStrings(a.git, b.git);
        try t.expectEqualStrings(a.rev, b.rev);
    }
    try t.expectEqualStrings(u.feedstock, v.feedstock);
    try t.expectEqualStrings(u.commit, v.commit);
    try t.expectEqualStrings(u.licenses_from orelse "", v.licenses_from orelse "");
}

test "readSources: the writer's own output read back; file lines and a written: note left out" {
    var a = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer a.deinit();
    const arena = a.allocator();
    var rs = try fixtures(arena);
    rs[0].upstream = .{
        .sources = &.{
            .{ .url = "https://ftp.gnu.org/gnu/make/make-4.4.1.tar.gz", .sha256 = "dd16" },
            .{ .url = "https://a/x.tar.gz", .md5 = "9e10" },
            .{ .git = "https://github.com/o/r.git", .rev = "v1.2" },
            .{ .url = "https://a/y.zip" },
            // a repository with no revision stays a repository
            .{ .git = "https://github.com/o/b.git" },
        },
        .feedstock = "https://github.com/conda-forge/make-feedstock",
        .commit = "1060",
        .licenses_from = "https://ftp.gnu.org/gnu/make/make-4.4.1.tar.gz",
    };
    // no upstream read: the writer says unknown twice, read back as none
    rs[1].upstream = .{};
    var c = try findInEnv(&rs, "lib/libomp.so", "lib/libomp.so");
    c.copy.changed = .{ .how = "strip --strip-debug (build.zig's vendor step)", .sha256 = "bbbb" };
    const copies = [_]Copy{ try find(&rs, "bin/make", "bin/make"), try find(&rs, "include/omp.h", "include/omp.h"), c.copy };
    var aw: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer aw.deinit();
    try aw.writer.writeAll("written: r-zig's toolchain build (zigbuild/toolchain/build.zig), a note\nfile: fstab -> fstab 7515\n\n");
    try writeSources(std.testing.allocator, &aw.writer, &copies);
    const back = try readSources(arena, aw.written());
    try std.testing.expectEqual(@as(usize, 2), back.len);
    // the writer's order, by name
    try expectSameRecord(rs[1], back[0]);
    try expectSameRecord(rs[0], back[1]);
    // r-zig's own builds: the feedstock is this repository and a path
    const own = try readSources(arena,
        \\package: zip
        \\version: 3.0
        \\build: zig0.17.1_x86_64-windows-gnu
        \\url: https://downloads.sourceforge.net/zip30.tar.gz
        \\sha256: f0e8
        \\license: Info-ZIP
        \\source: https://downloads.sourceforge.net/zip30.tar.gz sha256:f0e8
        \\feedstock: https://github.com/luciorq/r-zig-pixi zigbuild/zip/build.zig
        \\file: zip.exe -> bin/zip.exe 1234
    );
    try std.testing.expectEqual(@as(usize, 1), own.len);
    try std.testing.expectEqualStrings("zigbuild/zip/build.zig", own[0].upstream.?.commit);
    try std.testing.expectEqualStrings("f0e8", own[0].upstream.?.sources[0].sha256);
}

test "SOURCES: a zig-libs archive's linked: lines after the block's file: lines, by the binary; read back" {
    var a = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer a.deinit();
    const arena = a.allocator();
    var z = try parse(arena,
        \\{
        \\  "build": "zig_d27c588_2", "name": "zig-zlib", "version": "1.3.1",
        \\  "license": "Zlib", "sha256": "77aa",
        \\  "url": "https://prefix.dev/universe/linux-64/zig-zlib-1.3.1-zig_d27c588_2.conda",
        \\  "files": ["zig-libs/x86_64-linux-gnu/lib/libz.a", "zig-libs/x86_64-linux-gnu/licenses/zlib/LICENSE"],
        \\  "paths_data": {"paths": [
        \\    {"_path": "zig-libs/x86_64-linux-gnu/lib/libz.a", "sha256": "5a5a"},
        \\    {"_path": "zig-libs/x86_64-linux-gnu/licenses/zlib/LICENSE", "sha256": "1c1c"}
        \\  ]}
        \\}
    );
    z.upstream = .{};
    const rs = [_]Record{z};
    var l1 = try find(&rs, "zig-libs/x86_64-linux-gnu/lib/libz.a", "lib/R/modules/internet.so");
    l1.linked = true;
    var l2 = try find(&rs, "zig-libs/x86_64-linux-gnu/lib/libz.a", "lib/R/lib/libR.so");
    l2.linked = true;
    const f = try find(&rs, "zig-libs/x86_64-linux-gnu/licenses/zlib/LICENSE", "share/x/LICENSE");
    var aw: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer aw.deinit();
    try writeSources(std.testing.allocator, &aw.writer, &.{ l1, f, l2 });
    try std.testing.expect(mem.endsWith(u8, aw.written(),
        \\file: zig-libs/x86_64-linux-gnu/licenses/zlib/LICENSE -> share/x/LICENSE 1c1c
        \\linked: zig-libs/x86_64-linux-gnu/lib/libz.a -> lib/R/lib/libR.so 5a5a
        \\linked: zig-libs/x86_64-linux-gnu/lib/libz.a -> lib/R/modules/internet.so 5a5a
        \\
    ));
    const back = try readSources(arena, aw.written());
    try std.testing.expectEqual(@as(usize, 1), back.len);
    try std.testing.expectEqualStrings("zig-zlib", back[0].name);
    try std.testing.expectEqualStrings("zig_d27c588_2", back[0].build);
}

test "SOURCES: a linked: line that names a package (zig-cmake's LINKED list) as <name> <version> <build> -> <to>; read back" {
    var a = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer a.deinit();
    const arena = a.allocator();
    var z = try parse(arena,
        \\{
        \\  "build": "zig_1afed69_2", "name": "zig-cmake", "version": "4.4.5",
        \\  "license": "BSD-3-Clause", "sha256": "77aa",
        \\  "url": "https://prefix.dev/universe/linux-64/zig-cmake-4.4.5-zig_1afed69_2.conda",
        \\  "files": ["zig-libs/x86_64-linux-gnu/bin/cmake"],
        \\  "paths_data": {"paths": [{"_path": "zig-libs/x86_64-linux-gnu/bin/cmake", "sha256": "5a5a"}]}
        \\}
    );
    z.upstream = .{};
    const rs = [_]Record{z};
    const f = try find(&rs, "zig-libs/x86_64-linux-gnu/bin/cmake", "bin/cmake");
    const p: Copy = .{ .record = &rs[0], .from = "zig-zlib", .to = "bin/cmake", .sha256 = "", .linked = true, .package = .{ .version = "1.3.1", .build = "zig_750c4f2_4" } };
    var aw: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer aw.deinit();
    try writeSources(std.testing.allocator, &aw.writer, &.{ p, f });
    try std.testing.expect(mem.endsWith(u8, aw.written(),
        \\file: zig-libs/x86_64-linux-gnu/bin/cmake -> bin/cmake 5a5a
        \\linked: zig-zlib 1.3.1 zig_750c4f2_4 -> bin/cmake
        \\
    ));
    const back = try readSources(arena, aw.written());
    try std.testing.expectEqualStrings("zig-cmake", back[0].name);
    // a package line that is not linked:, or a blank in its version, is refused
    var aw2: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer aw2.deinit();
    var q = p;
    q.linked = false;
    try std.testing.expectError(error.PackageNotLinked, writeSources(std.testing.allocator, &aw2.writer, &.{q}));
    q = p;
    q.package = .{ .version = "1.3 1", .build = "b" };
    try std.testing.expectError(error.BlankInPath, writeSources(std.testing.allocator, &aw2.writer, &.{q}));
}

test "writeRecord: the R tree's blocks with no file line, read back; r-zig's empty sha256 too" {
    var a = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer a.deinit();
    const arena = a.allocator();
    const rs = try fixtures(arena);
    const own: Record = .{
        .name = "r-zig",
        .version = "4.6.2",
        .build = "zig0.17.1_x86_64-linux",
        .url = "https://github.com/luciorq/r-zig-pixi",
        .license = "MIT",
        .upstream = .{
            .sources = &.{.{ .git = "https://github.com/luciorq/r-zig-pixi" }},
            .feedstock = "https://github.com/luciorq/r-zig-pixi",
            .commit = "build.zig zigbuild/",
        },
    };
    const zig: Record = .{
        .name = "zig",
        .version = "0.17.1",
        .build = "89c0722_0",
        .url = "https://conda.anaconda.org/conda-forge/linux-64/zig-0.17.1-89c0722_0.conda",
        .sha256 = "5e4c",
        .license = "MIT AND LGPL-2.1-or-later",
        .upstream = .{
            .sources = &.{.{ .url = "https://ziglang.org/download/0.17.1/zig-0.17.1.tar.xz", .sha256 = "1e89" }},
            .feedstock = "https://github.com/conda-forge/zig-feedstock",
            .commit = "096b",
        },
    };
    const copies = [_]Copy{try find(&rs, "bin/make", "bin/make")};
    var aw: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer aw.deinit();
    try writeSources(std.testing.allocator, &aw.writer, &copies);
    for ([_]*const Record{ &own, &zig }) |r| {
        try aw.writer.writeByte('\n');
        try writeRecord(&aw.writer, r);
    }
    try std.testing.expect(mem.indexOf(u8, aw.written(), "\nsha256: \nlicense: MIT\n") != null);
    const back = try readSources(arena, aw.written());
    try std.testing.expectEqual(@as(usize, 3), back.len);
    try expectSameRecord(own, back[1]);
    try expectSameRecord(zig, back[2]);
}

test "sourcesNamed: zig's release tarball, not the bootstrap zig; every source when none is" {
    var a = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer a.deinit();
    const arena = a.allocator();
    const both = [_]Source{
        .{ .url = "https://ziglang.org/download/0.17.1/zig-0.17.1.tar.xz", .sha256 = "1e89" },
        .{ .url = "https://ziglang.org/download/0.17.1/zig-x86_64-linux-0.17.1.tar.xz", .sha256 = "3581" },
    };
    const got = try sourcesNamed(arena, &both, "zig-0.17.1.tar.xz");
    try std.testing.expectEqual(@as(usize, 1), got.len);
    try std.testing.expectEqualStrings("1e89", got[0].sha256);
    const git = [_]Source{.{ .git = "https://github.com/ziglang/zig", .rev = "0.17.1" }};
    try std.testing.expectEqual(@as(usize, 1), (try sourcesNamed(arena, &git, "zig-0.17.1.tar.xz")).len);
}

test "readSources: a line it does not know is an error" {
    var a = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer a.deinit();
    const arena = a.allocator();
    try std.testing.expectError(error.BadSourcesLine, readSources(arena, "package: x\nbogus: y\n"));
    try std.testing.expectError(error.BadSourcesLine, readSources(arena, "package: x\nsource: https://a sha1:00\n"));
    try std.testing.expectError(error.BadSourcesLine, readSources(arena, "file: a -> b 00\n"));
    try std.testing.expectError(error.BadSourcesLine, readSources(arena, "written: a note\nlicense: MIT\n"));
    try std.testing.expectError(error.BadSourcesLine, readSources(arena, "package: x\npackage: y\n"));
    try std.testing.expectEqual(@as(usize, 0), (try readSources(arena, "")).len);
}
