//! Whether a link's input objects have debug info: the fact the strip
//! rule (link_rules.zig, register M-6) needs, and that only reading the
//! objects gives. `rewrite` reads no file, so the caller computes it
//! here and gives it as `Facts.debug_inputs`.
//!
//! Why it matters: a debug build whose link line has no -g. R CMD
//! SHLIB's link line carries LDFLAGS, not CFLAGS: a package built for
//! devtools::load_all(), or with `CFLAGS = -g -O2` in ~/.R/Makevars, has
//! -g on its compile lines only. Its objects carry DWARF, so the library
//! must keep it (and on linux its .symtab, on macOS its debug map, which
//! points at those objects).
//!
//! An input object has debug info when it is an ELF relocatable object
//! with a .debug_info section (or .zdebug_info, the old compressed
//! form), or a 64-bit Mach-O object (MH_OBJECT) with a __debug_info (or
//! __zdebug_info) section in segment __DWARF. Every -g gives one. Other
//! DWARF sections alone are no debug info: Boost's headers put a gdb
//! script in .debug_gdb_scripts in every object that includes
//! Boost.Unordered, Interprocess or JSON (BH 1.90), and an assembler's
//! `.cfi_sections .debug_frame` makes a .debug_frame.
//!
//! An ELF object is read only as far as needed: its ELF header, its
//! section headers, and the first bytes of the name of each section that
//! could be DWARF's (PROGBITS, not loaded). A Mach-O object: its header
//! and load commands. Not read:
//!   - archives (.a). A member's debug info reaches the library only when
//!     the link pulls the member in, which only the linker knows. Their
//!     DWARF is often their own build's choice, not the package's
//!     (oneTBB's CMake defaults to RelWithDebInfo), so reading them would
//!     bring zig's libc++ DWARF back into release builds. It would also
//!     take reading every member's headers.
//!   - shared libraries. A link does not copy their debug info.
//!   - inputs named otherwise than *.o.
//!   - response files (@file). `anyInput` reads the words it is given;
//!     a caller whose links name their objects in a response file
//!     expands it first (as zig cc reads it), and also gives `rewrite`
//!     the expanded words if a -g in the file is to count.
//! A file that cannot be read, or is no ELF relocatable object nor
//! 64-bit Mach-O object (an LLVM bitcode object from -flto, a universal
//! object, a 32-bit Mach-O object), counts as one without debug info.
const std = @import("std");
const mem = std.mem;
const Io = std.Io;
const elf = std.elf;
const macho = std.macho;

/// Whether an input of the command `words` (the words given to zig cc)
/// is an object named *.o with debug info (`hasDebugInfo`). The value
/// for `Facts.debug_inputs`. An input is a word that is no option and
/// no option's value (`-o`'s included); `-` (standard input) is none.
pub fn anyInput(io: Io, words: []const []const u8) bool {
    var i: usize = 0;
    while (i < words.len) : (i += 1) {
        const x = words[i];
        if (mem.eql(u8, x, "-o") or takes_value.has(x)) {
            i += 1;
        } else if (x.len > 0 and x[0] != '-' and mem.endsWith(u8, x, ".o") and hasDebugInfo(io, x)) {
            return true;
        }
    }
    return false;
}

/// Options that read the next word as their value (clang's separate
/// forms seen on compile and link lines, and flang's): that word is no
/// input.
const takes_value = std.StaticStringMap(void).initComptime(.{
    .{"-Xlinker"},         .{"-Xclang"},                .{"-Xpreprocessor"},         .{"-Xassembler"},
    .{"-Xanalyzer"},       .{"-Xopenmp-target"},        .{"-x"},                     .{"-MF"},
    .{"-MT"},              .{"-MQ"},                    .{"-MJ"},                    .{"-include"},
    .{"-imacros"},         .{"-include-pch"},           .{"-isystem"},               .{"-idirafter"},
    .{"-iquote"},          .{"-iprefix"},               .{"-iwithprefix"},           .{"-iwithprefixbefore"},
    .{"-isysroot"},        .{"-iframework"},            .{"-cxx-isystem"},           .{"-I"},
    .{"-L"},               .{"-D"},                     .{"-U"},                     .{"-l"},
    .{"-F"},               .{"-B"},                     .{"-framework"},             .{"-weak_framework"},
    .{"-arch"},            .{"-target"},                .{"-z"},                     .{"-u"},
    .{"-T"},               .{"-e"},                     .{"-rpath"},                 .{"-install_name"},
    .{"-current_version"}, .{"-compatibility_version"}, .{"-exported_symbols_list"}, .{"-unexported_symbols_list"},
    .{"-bundle_loader"},   .{"-mllvm"},                 .{"--param"},                .{"--sysroot"},
    .{"-dependency-file"}, .{"-undefined"},             .{"-force_load"},            .{"-multiply_defined"},
    .{"-Xflang"},          .{"-J"},                     .{"-module-dir"},            .{"-fintrinsic-modules-path"},
});

/// Whether `path` is an ELF relocatable object with a .debug_info or
/// .zdebug_info section, or a 64-bit Mach-O object with a __debug_info or
/// __zdebug_info section in __DWARF. false when it cannot be read or is
/// no such object.
pub fn hasDebugInfo(io: Io, path: []const u8) bool {
    var file = Io.Dir.cwd().openFile(io, path, .{}) catch return false;
    defer file.close(io);
    var buf: [4096]u8 = undefined;
    var r = file.reader(io, &buf);
    const magic = r.interface.peekInt(u32, .little) catch return false;
    if (magic == macho.MH_MAGIC_64) return machoDebugSection(&r) catch false;
    return elfDebugSection(&r) catch false;
}

/// ELF's SHN_XINDEX (std.elf has no name for it).
const shn_xindex = 0xffff;

fn elfDebugSection(r: *Io.File.Reader) !bool {
    const h = try elf.Header.read(&r.interface);
    if (h.type != .REL or h.shoff == 0) return false;
    // 65280 sections or more (a large C++ object): their number is in
    // section 0's sh_size, the name table's index in its sh_link
    var count: u64 = h.shnum;
    var names: u64 = h.shstrndx;
    if (count == 0 or names == shn_xindex) {
        const s0 = try section(r, h, 0);
        if (count == 0) count = s0.sh_size;
        if (names == shn_xindex) names = s0.sh_link;
    }
    if (names >= count) return false;
    const names_offset = (try section(r, h, names)).sh_offset;
    var i: u64 = 1;
    while (i < count) : (i += 1) {
        const s = try section(r, h, i);
        // DWARF's sections are PROGBITS and not loaded
        if (s.sh_type != @backingInt(elf.SHT.PROGBITS) or s.sh_flags & elf.SHF_ALLOC != 0) continue;
        var name: [".zdebug_info".len]u8 = undefined;
        const n = try r.file.readPositionalAll(r.io, &name, names_offset +| s.sh_name);
        if (mem.startsWith(u8, name[0..n], ".debug_info") or mem.startsWith(u8, name[0..n], ".zdebug_info")) return true;
    }
    return false;
}

/// An object's sections are in its load commands' LC_SEGMENT_64 (one,
/// unnamed, in clang's), DWARF's in segment __DWARF.
fn machoDebugSection(r: *Io.File.Reader) !bool {
    const h = try r.interface.takeStruct(macho.mach_header_64, .little);
    if (h.filetype != macho.MH_OBJECT) return false;
    var off: u64 = @sizeOf(macho.mach_header_64);
    for (0..h.ncmds) |_| {
        try r.seekTo(off);
        const cmd = try r.interface.takeInt(u32, .little);
        const size = try r.interface.takeInt(u32, .little);
        if (size < 8) return false;
        if (cmd == @backingInt(macho.LC.SEGMENT_64)) {
            try r.seekTo(off + @offsetOf(macho.segment_command_64, "nsects"));
            const n = try r.interface.takeInt(u32, .little);
            // A segment's section headers lie inside its load command.
            if (size < @sizeOf(macho.segment_command_64) + @as(u64, n) * @sizeOf(macho.section_64)) return false;
            try r.seekTo(off + @sizeOf(macho.segment_command_64));
            for (0..n) |_| {
                const s = try r.interface.takeStruct(macho.section_64, .little);
                if (!mem.eql(u8, s.segName(), "__DWARF")) continue;
                if (mem.eql(u8, s.sectName(), "__debug_info") or mem.eql(u8, s.sectName(), "__zdebug_info")) return true;
            }
        }
        off += size;
    }
    return false;
}

/// Section header `i`, in ELF64's form.
fn section(r: *Io.File.Reader, h: elf.Header, i: u64) !elf.Elf64_Shdr {
    const size: u64 = if (h.is_64) @sizeOf(elf.Elf64_Shdr) else @sizeOf(elf.Elf32_Shdr);
    try r.seekTo(h.shoff +| i *| size);
    return elf.takeSectionHeader(&r.interface, h.is_64, h.endian);
}

// ---------------------------------------------------------------------------

const testing = std.testing;

// `int f(void) { return 1; }` (f.c), compiled by conda-forge's zig 0.16.0:
//   zig cc -target x86_64-linux-gnu -O2 -g -fdebug-compilation-dir=. -c f.c -o f-g.o
//   zig cc -target x86_64-linux-gnu -O2 -g0 -c f.c -o f-g0.o
// f-g.o has .debug_abbrev, .debug_info, .debug_str and .debug_line;
// f-g0.o has no .debug_* section. f-gdb.o is f-g0.o plus a gdb script in
// .debug_gdb_scripts, as Boost's headers put one (f-gdb.c: f.c and a
// `.pushsection ".debug_gdb_scripts", "MS",%progbits,1` asm block, -g0).
// The same f.c as Mach-O objects, by conda-forge's zig 0.17.0:
//   zig cc -target aarch64-macos -O2 -g -fdebug-compilation-dir=. -c f.c -o f-g-macos.o
//   zig cc -target aarch64-macos -O2 -g0 -c f.c -o f-g0-macos.o
// f-g-macos.o has __debug_abbrev, __debug_info, __debug_str and
// __debug_line in __DWARF; f-g0-macos.o has __text and
// __compact_unwind only.
const f_g = @embedFile("testdata/f-g.o");
const f_g_macos = @embedFile("testdata/f-g-macos.o");
const f_g0_macos = @embedFile("testdata/f-g0-macos.o");
const f_g0 = @embedFile("testdata/f-g0.o");
const f_gdb = @embedFile("testdata/f-gdb.o");

/// A temporary directory for the test's files, and their absolute paths.
const Fixture = struct {
    arena: std.heap.ArenaAllocator,
    tmp: testing.TmpDir,
    root: []const u8,

    /// In place, since `a` points into the fixture.
    fn init(f: *Fixture) !void {
        f.arena = .init(testing.allocator);
        f.tmp = testing.tmpDir(.{});
        f.root = try f.tmp.dir.realPathFileAlloc(testing.io, ".", f.arena.allocator());
    }

    fn deinit(f: *Fixture) void {
        f.tmp.cleanup();
        f.arena.deinit();
    }

    fn a(f: *Fixture) mem.Allocator {
        return f.arena.allocator();
    }

    /// <root>/<sub>
    fn path(f: *Fixture, sub: []const u8) []const u8 {
        return std.fs.path.join(f.a(), &.{ f.root, sub }) catch @panic("OOM");
    }

    fn write(f: *Fixture, sub: []const u8, data: []const u8) !void {
        try f.tmp.dir.writeFile(testing.io, .{ .sub_path = sub, .data = data });
    }

    fn has(f: *Fixture, sub: []const u8) bool {
        return hasDebugInfo(testing.io, f.path(sub));
    }
};

/// `bytes` as an object with ELF's extended section numbering, as one with
/// 65280 sections or more has: e_shnum 0 and e_shstrndx SHN_XINDEX, the
/// real values in section 0's sh_size and sh_link.
fn extended(a: mem.Allocator, bytes: []const u8) ![]u8 {
    const b = try a.dupe(u8, bytes);
    const shoff: usize = @intCast(mem.readInt(u64, b[40..48], .little));
    mem.writeInt(u64, b[shoff + 32 ..][0..8], mem.readInt(u16, b[60..62], .little), .little);
    mem.writeInt(u32, b[shoff + 40 ..][0..4], mem.readInt(u16, b[62..64], .little), .little);
    mem.writeInt(u16, b[60..62], 0, .little);
    mem.writeInt(u16, b[62..64], shn_xindex, .little);
    return b;
}

test hasDebugInfo {
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    try f.write("f-g.o", f_g);
    try f.write("f-g0.o", f_g0);
    try testing.expect(f.has("f-g.o"));
    try testing.expect(!f.has("f-g0.o"));
    // a .debug_* section that is no debug info: Boost's gdb script
    try f.write("f-gdb.o", f_gdb);
    try testing.expect(!f.has("f-gdb.o"));
    // extended section numbering
    try f.write("x-g.o", try extended(f.a(), f_g));
    try f.write("x-g0.o", try extended(f.a(), f_g0));
    try testing.expect(f.has("x-g.o"));
    try testing.expect(!f.has("x-g0.o"));
    // not a relocatable object: f-g.o's bytes as a shared library's (ET_DYN)
    const dyn = try f.a().dupe(u8, f_g);
    mem.writeInt(u16, dyn[16..18], @backingInt(elf.ET.DYN), .little);
    try f.write("dyn.o", dyn);
    try testing.expect(!f.has("dyn.o"));
    // cut short, empty, an archive, text, a directory, no file: none
    try f.write("short.o", f_g[0..1024]);
    try f.write("header.o", f_g[0..64]);
    try f.write("empty.o", "");
    try f.write("ar.o", "!<arch>\n" ++ f_g);
    try f.write("text.o", "INPUT(f-g.o)\n");
    try f.tmp.dir.createDirPath(testing.io, "dir.o");
    for ([_][]const u8{ "short.o", "header.o", "empty.o", "ar.o", "text.o", "dir.o", "nowhere.o" }) |p| {
        try testing.expect(!f.has(p));
    }
}

/// `bytes` with each occurrence of `from` replaced by `to`, as long.
fn renamed(a: mem.Allocator, bytes: []const u8, from: []const u8, to: []const u8) ![]u8 {
    const b = try a.dupe(u8, bytes);
    var i: usize = 0;
    while (mem.findPos(u8, b, i, from)) |at| : (i = at + from.len) @memcpy(b[at..][0..to.len], to);
    return b;
}

test "hasDebugInfo: Mach-O objects" {
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    try f.write("g.o", f_g_macos);
    try f.write("g0.o", f_g0_macos);
    try testing.expect(f.has("g.o"));
    try testing.expect(!f.has("g0.o"));
    // other DWARF sections alone, and __debug_info in another segment: none
    try f.write("noinfo.o", try renamed(f.a(), f_g_macos, "__debug_info", "__debug_infx"));
    try testing.expect(!f.has("noinfo.o"));
    try f.write("seg.o", try renamed(f.a(), f_g_macos, "__DWARF", "__DWARX"));
    try testing.expect(!f.has("seg.o"));
    // the old compressed name counts
    try f.write("z.o", try renamed(f.a(), f_g_macos, "__debug_info\x00\x00\x00\x00", "__zdebug_info\x00\x00\x00"));
    try testing.expect(f.has("z.o"));
    // not an object: g.o's bytes as a dylib's (MH_DYLIB)
    const dylib = try f.a().dupe(u8, f_g_macos);
    mem.writeInt(u32, dylib[12..16], macho.MH_DYLIB, .little);
    try f.write("dylib.o", dylib);
    try testing.expect(!f.has("dylib.o"));
    // a universal object, 32-bit magic, cut short, header alone: none
    try f.write("fat.o", "\xca\xfe\xba\xbe\x00\x00\x00\x01" ++ f_g_macos);
    const m32 = try f.a().dupe(u8, f_g_macos);
    mem.writeInt(u32, m32[0..4], macho.MH_MAGIC, .little);
    try f.write("m32.o", m32);
    try f.write("short.o", f_g_macos[0..300]);
    try f.write("header.o", f_g_macos[0..32]);
    // a segment command whose section headers overrun it (its nsects, or
    // its cmdsize; the object's first command is its one segment): none
    try testing.expectEqual(@backingInt(macho.LC.SEGMENT_64), mem.readInt(u32, f_g_macos[32..36], .little));
    const nsects = 32 + @offsetOf(macho.segment_command_64, "nsects");
    const many = try f.a().dupe(u8, f_g_macos);
    mem.writeInt(u32, many[nsects..][0..4], 0xffffffff, .little);
    try f.write("many.o", many);
    const small = try f.a().dupe(u8, f_g_macos);
    mem.writeInt(u32, small[36..40], @sizeOf(macho.segment_command_64), .little);
    try f.write("small.o", small);
    for ([_][]const u8{ "fat.o", "m32.o", "short.o", "header.o", "many.o", "small.o" }) |p| {
        try testing.expect(!f.has(p));
    }
}

test anyInput {
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    const io = testing.io;
    try f.write("f-g.o", f_g);
    try f.write("f-g0.o", f_g0);
    try f.write("f-gdb.o", f_gdb);
    try f.write("g.o", f_g_macos);
    try f.write("g0.o", f_g0_macos);
    const g = f.path("f-g.o");
    const g0 = f.path("f-g0.o");
    // objects without debug info (a release object that includes
    // Boost.Unordered too), sources, names that are no file
    try testing.expect(!anyInput(io, &.{ "-shared", "-o", "p.so", g0, f.path("f-gdb.o"), "a.o", "-lR" }));
    try testing.expect(!anyInput(io, &.{ "-o", "conftest", "-O2", "conftest.c" }));
    try testing.expect(!anyInput(io, &.{ "-dynamiclib", "-undefined", "dynamic_lookup", "-o", "p.so", f.path("g0.o") }));
    // one object with debug info is enough, ELF or Mach-O
    try testing.expect(anyInput(io, &.{ "-shared", "-L/r/lib", "-o", "p.so", g0, g, "-lR" }));
    try testing.expect(anyInput(io, &.{ "-o", "prog", g }));
    try testing.expect(anyInput(io, &.{ "-dynamiclib", "-o", "p.so", f.path("g.o") }));
    // archives, shared libraries, other names: not read
    for ([_][]const u8{ "libx.a", "libx.so", "libx.so.1", "libx.dylib", "x.obj", "x.lo" }) |name| {
        try f.write(name, f_g);
        try testing.expect(!anyInput(io, &.{ "-shared", "-o", "p.so", g0, f.path(name) }));
    }
    // the output, and another option's value: no input
    try testing.expect(!anyInput(io, &.{ "-r", "-o", g, g0 }));
    try testing.expect(!anyInput(io, &.{ "-shared", "-Xlinker", g, "-o", "p.so", g0 }));
    // a response file: not read
    try f.write("g.rsp", g);
    try testing.expect(!anyInput(io, &.{ "-shared", "-o", "p.so", try std.fmt.allocPrint(f.a(), "@{s}", .{f.path("g.rsp")}) }));
}
