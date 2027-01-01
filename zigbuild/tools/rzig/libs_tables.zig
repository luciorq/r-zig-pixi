//! The two tables of libraries on demand (G36, libs.zig), std only, so
//! zigbuild/tools/zig_libs_tables.zig (which writes the manifest and
//! checks both against pixi.lock) reads them as rzig does. Their format
//! is libs.zig's header.
const std = @import("std");
const mem = std.mem;

pub const Pkg = struct {
    name: []const u8,
    version: []const u8,
    build: []const u8,
    file: []const u8,
    sha256: []const u8,
    size: u64,
    depends: []const []const u8,
};

pub const Manifest = struct {
    subdir: []const u8,
    triple: []const u8,
    channel: []const u8,
    pkgs: std.StringArrayHashMapUnmanaged(Pkg) = .empty,
    /// pkg-config module -> package
    pcs: std.StringHashMapUnmanaged([]const u8) = .empty,
    /// libfoo.a -> package
    libs: std.StringHashMapUnmanaged([]const u8) = .empty,
    tools: std.StringHashMapUnmanaged(void) = .empty,
    /// package -> its files the pc and lib rows name (lib/pkgconfig/x.pc,
    /// lib/libx.a): how another zig-libs directory is seen to have it
    markers: std.StringHashMapUnmanaged(std.ArrayList([]const u8)) = .empty,
};

fn fields(line: []const u8, out: [][]const u8) !usize {
    var n: usize = 0;
    var it = mem.splitScalar(u8, line, '\t');
    while (it.next()) |x| : (n += 1) {
        if (n == out.len) return error.BadRow;
        out[n] = x;
    }
    return n;
}

fn commaList(a: mem.Allocator, s: []const u8) ![]const []const u8 {
    var out: std.ArrayList([]const u8) = .empty;
    if (mem.eql(u8, s, "-") or s.len == 0) return out.items;
    var it = mem.splitScalar(u8, s, ',');
    while (it.next()) |x| if (x.len > 0) try out.append(a, x);
    return out.items;
}

pub fn parseManifest(a: mem.Allocator, text: []const u8) !Manifest {
    var lines = mem.splitScalar(u8, text, '\n');
    var h: [5][]const u8 = undefined;
    const hn = try fields(mem.trimEnd(u8, lines.first(), "\r"), &h);
    if (hn < 1 or !mem.eql(u8, h[0], "#rzlibs-manifest")) return error.NotAManifest;
    if (hn != 5) return error.BadHeader;
    if (!mem.eql(u8, h[1], "1")) return error.ManifestVersion;
    var m: Manifest = .{ .subdir = h[2], .triple = h[3], .channel = mem.trimEnd(u8, h[4], "/") };
    while (lines.next()) |raw| {
        const line = mem.trimEnd(u8, raw, "\r");
        if (line.len == 0 or line[0] == '#') continue;
        var f: [8][]const u8 = undefined;
        const n = try fields(line, &f);
        if (mem.eql(u8, f[0], "pkg") and n == 8) {
            const size = std.fmt.parseInt(u64, f[6], 10) catch return error.BadRow;
            if (f[5].len != 64) return error.BadRow;
            if ((try m.pkgs.fetchPut(a, f[1], .{ .name = f[1], .version = f[2], .build = f[3], .file = f[4], .sha256 = f[5], .size = size, .depends = try commaList(a, f[7]) })) != null) return error.DuplicatePackage;
        } else if ((mem.eql(u8, f[0], "pc") or mem.eql(u8, f[0], "lib")) and n == 3) {
            const pc = f[0][0] == 'p';
            try (if (pc) &m.pcs else &m.libs).put(a, f[1], f[2]);
            const g = try m.markers.getOrPut(a, f[2]);
            if (!g.found_existing) g.value_ptr.* = .empty;
            try g.value_ptr.append(a, if (pc) try std.fmt.allocPrint(a, "lib/pkgconfig/{s}.pc", .{f[1]}) else try std.fmt.allocPrint(a, "lib/{s}", .{f[1]}));
        } else if (mem.eql(u8, f[0], "hdr") and n == 3) {
            // manifest.py --headers: not used here
        } else if (mem.eql(u8, f[0], "tool") and n == 2) {
            try m.tools.put(a, f[1], {});
        } else return error.BadRow;
    }
    // every depends names a package of the manifest
    for (m.pkgs.values()) |p| for (p.depends) |d| if (!m.pkgs.contains(d)) return error.DanglingDepends;
    return m;
}

pub const Tool = struct { program: []const u8, package: []const u8 };
pub const Need = struct { libs: []const []const u8, tools: []const Tool };

pub const Needs = struct {
    subdir: []const u8,
    rows: std.StringHashMapUnmanaged(Need) = .empty,
};

pub fn parseNeeds(a: mem.Allocator, text: []const u8) !Needs {
    var lines = mem.splitScalar(u8, text, '\n');
    var h: [3][]const u8 = undefined;
    const hn = try fields(mem.trimEnd(u8, lines.first(), "\r"), &h);
    if (hn < 1 or !mem.eql(u8, h[0], "#rzig-needs")) return error.NotANeedsMap;
    if (hn != 3) return error.BadHeader;
    if (!mem.eql(u8, h[1], "1")) return error.NeedsVersion;
    var nd: Needs = .{ .subdir = h[2] };
    var columns = false;
    while (lines.next()) |raw| {
        const line = mem.trimEnd(u8, raw, "\r");
        if (line.len == 0 or line[0] == '#') continue;
        var f: [3][]const u8 = undefined;
        if (try fields(line, &f) != 3) return error.BadRow;
        if (!columns) {
            if (!mem.eql(u8, f[0], "package") or !mem.eql(u8, f[1], "libs") or !mem.eql(u8, f[2], "tools")) return error.BadColumns;
            columns = true;
            continue;
        }
        var tools: std.ArrayList(Tool) = .empty;
        for (try commaList(a, f[2])) |t| {
            const colon = mem.findScalar(u8, t, ':') orelse return error.BadTool;
            if (colon == 0 or colon + 1 == t.len) return error.BadTool;
            try tools.append(a, .{ .program = t[0..colon], .package = t[colon + 1 ..] });
        }
        if ((try nd.rows.fetchPut(a, f[0], .{ .libs = try commaList(a, f[1]), .tools = tools.items })) != null) return error.DuplicateRow;
    }
    if (!columns) return error.BadColumns;
    return nd;
}

/// The package a name stands for: a package (zig-foo; foo), a pkg-config
/// module, a library (libfoo.a, -lfoo, foo, libfoo).
pub fn resolve(a: mem.Allocator, m: *const Manifest, name: []const u8) !?[]const u8 {
    if (m.pkgs.getKey(name)) |p| return p;
    if (m.pcs.get(name)) |p| return p;
    if (m.libs.get(name)) |p| return p;
    const n = if (mem.startsWith(u8, name, "-l")) name[2..] else name;
    if (m.libs.get(try std.fmt.allocPrint(a, "lib{s}.a", .{n}))) |p| return p;
    if (m.libs.get(try std.fmt.allocPrint(a, "{s}.a", .{n}))) |p| return p;
    return m.pkgs.getKey(try std.fmt.allocPrint(a, "zig-{s}", .{n}));
}

/// `name` and what it depends on, each once, a package after the ones it
/// depends on (parseManifest checked that every depends is a package).
pub fn closure(a: mem.Allocator, m: *const Manifest, name: []const u8, seen: *std.StringHashMapUnmanaged(void), order: *std.ArrayList([]const u8)) !void {
    if ((try seen.getOrPut(a, name)).found_existing) return;
    const p = m.pkgs.get(name) orelse return error.NoSuchPackage;
    for (p.depends) |d| try closure(a, m, d, seen, order);
    try order.append(a, name);
}

// ---------------------------------------------------------------------------

const testing = std.testing;

pub const test_manifest =
    "#rzlibs-manifest\t1\tlinux-64\tx86_64-linux-gnu\thttps://example.invalid/ch/\n" ++
    "pkg\tzig-a\t1.0\tzig_x_1\tzig-a-1.0-zig_x_1.conda\tSHA_A\t10\tzig-b\n" ++
    "pkg\tzig-b\t2.0\tzig_y_0\tzig-b-2.0-zig_y_0.conda\tSHA_B\t20\t-\n" ++
    "pkg\tzig-cmake\t4.4.5\tzig_z_2\tzig-cmake-4.4.5-zig_z_2.conda\tSHA_C\t30\t-\n" ++
    "tool\tzig-toolchain\n" ++
    "pc\ta\tzig-a\n" ++
    "pc\tb-1.0\tzig-b\n" ++
    "lib\tliba.a\tzig-a\n" ++
    "lib\tlibb.a\tzig-b\n" ++
    "hdr\ta.h\tzig-a\n";

pub fn testManifestText(a: mem.Allocator, shas: [3][]const u8) ![]u8 {
    var t: []const u8 = test_manifest;
    for ([_][]const u8{ "SHA_A", "SHA_B", "SHA_C" }, shas) |k, v| t = try mem.replaceOwned(u8, a, t, k, v);
    return @constCast(t);
}

pub const zeros = "0000000000000000000000000000000000000000000000000000000000000000";

test "parseManifest: rows, markers, depends; refusals" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const m = try parseManifest(a, try testManifestText(a, .{ zeros, zeros, zeros }));
    try testing.expectEqualStrings("x86_64-linux-gnu", m.triple);
    try testing.expectEqualStrings("https://example.invalid/ch", m.channel);
    try testing.expectEqual(@as(usize, 3), m.pkgs.count());
    try testing.expectEqualStrings("zig-b", m.pkgs.get("zig-a").?.depends[0]);
    try testing.expectEqual(@as(usize, 0), m.pkgs.get("zig-b").?.depends.len);
    try testing.expectEqual(@as(u64, 20), m.pkgs.get("zig-b").?.size);
    try testing.expectEqualStrings("lib/pkgconfig/a.pc", m.markers.get("zig-a").?.items[0]);
    try testing.expectEqualStrings("lib/liba.a", m.markers.get("zig-a").?.items[1]);
    try testing.expect(m.tools.contains("zig-toolchain"));
    try testing.expectError(error.NotAManifest, parseManifest(a, "pkg\tx\n"));
    try testing.expectError(error.ManifestVersion, parseManifest(a, "#rzlibs-manifest\t2\tl\tt\tc\n"));
    try testing.expectError(error.BadRow, parseManifest(a, "#rzlibs-manifest\t1\tl\tt\tc\npkg\tzig-a\t1\n"));
    try testing.expectError(error.BadRow, parseManifest(a, "#rzlibs-manifest\t1\tl\tt\tc\npkg\tzig-a\t1\tb\tf\tshort\t1\t-\n"));
    try testing.expectError(error.DanglingDepends, parseManifest(a, "#rzlibs-manifest\t1\tl\tt\tc\npkg\tzig-a\t1\tb\tf\t" ++ zeros ++ "\t1\tzig-none\n"));
    try testing.expectError(error.DuplicatePackage, parseManifest(a, "#rzlibs-manifest\t1\tl\tt\tc\npkg\tzig-a\t1\tb\tf\t" ++ zeros ++ "\t1\t-\npkg\tzig-a\t1\tb\tf\t" ++ zeros ++ "\t1\t-\n"));
    // CRLF lines (a checkout with autocrlf)
    const crlf = try parseManifest(a, "#rzlibs-manifest\t1\tl\tt\tc\r\npkg\tzig-a\t1\tb\tf\t" ++ zeros ++ "\t1\t-\r\n");
    try testing.expectEqual(@as(usize, 0), crlf.pkgs.get("zig-a").?.depends.len);
}

test "parseNeeds and the lookup: libs, tools, a package not in the map" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const nd = try parseNeeds(a, "#rzig-needs\t1\tlinux-64\n" ++
        "# made from build logs' link lines\n" ++
        "package\tlibs\ttools\n" ++
        "sf\tzig-gdal\t-\n" ++
        "terra\tzig-gdal,zig-onetbb\t-\n" ++
        "RcppParallel\tzig-onetbb\tcmake:zig-cmake\n" ++
        "nothing\t-\t-\n");
    try testing.expectEqualStrings("linux-64", nd.subdir);
    try testing.expectEqual(@as(usize, 2), nd.rows.get("terra").?.libs.len);
    const rp = nd.rows.get("RcppParallel").?;
    try testing.expectEqualStrings("cmake", rp.tools[0].program);
    try testing.expectEqualStrings("zig-cmake", rp.tools[0].package);
    try testing.expectEqual(@as(usize, 0), nd.rows.get("nothing").?.libs.len);
    try testing.expect(nd.rows.get("Sf") == null); // R's names are case-sensitive
    try testing.expect(nd.rows.get("ggplot2") == null);
    try testing.expectError(error.BadColumns, parseNeeds(a, "#rzig-needs\t1\tlinux-64\nsf\tzig-gdal\t-\n"));
    try testing.expectError(error.BadTool, parseNeeds(a, "#rzig-needs\t1\tl\npackage\tlibs\ttools\nx\t-\tcmake\n"));
    try testing.expectError(error.DuplicateRow, parseNeeds(a, "#rzig-needs\t1\tl\npackage\tlibs\ttools\nx\t-\t-\nx\t-\t-\n"));
    try testing.expectError(error.NotANeedsMap, parseNeeds(a, "package\tlibs\ttools\n"));
}

test "resolve and closure: names to packages, dependencies first" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const m = try parseManifest(a, try testManifestText(a, .{ zeros, zeros, zeros }));
    for ([_][]const u8{ "zig-a", "a", "liba.a", "-la", "liba" }) |n| try testing.expectEqualStrings("zig-a", (try resolve(a, &m, n)).?);
    try testing.expectEqualStrings("zig-b", (try resolve(a, &m, "b-1.0")).?);
    try testing.expect(try resolve(a, &m, "zig-toolchain") == null);
    try testing.expect(try resolve(a, &m, "nope") == null);
    var seen: std.StringHashMapUnmanaged(void) = .empty;
    var order: std.ArrayList([]const u8) = .empty;
    try closure(a, &m, "zig-a", &seen, &order);
    try closure(a, &m, "zig-b", &seen, &order);
    try testing.expectEqual(@as(usize, 2), order.items.len);
    try testing.expectEqualStrings("zig-b", order.items[0]);
    try testing.expectEqualStrings("zig-a", order.items[1]);
}
