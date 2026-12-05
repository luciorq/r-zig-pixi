//! openblas-zen-check: may pixi.toml's win-64 openblas pin (0.3.33) go?
//! (b15-blas OB-1; the cause is b14-openblas F1.)
//!
//!   zig run zigbuild/tools/openblas_zen_check.zig -- <openblas.dll>...
//!   (pixi run openblas-zen-check <openblas.dll>...)
//!
//! OpenBLAS 0.3.34 ends init_parameter() (kernel/setparam-ref.c) with a
//! block for Zen 4/5 CPUs: when the vendor is AuthenticAMD, compared as
//! `cmp $0x68747541` ("Auth"), it sets dgemm Q 512 in every x86_64 core
//! table, and on Windows that overruns the Haswell DGEMM kernel's stack
//! buffer (OpenBLAS #6013, conda-forge/openblas-feedstock#196). OpenBLAS
//! #6014 puts the block under `#ifndef NO_AVX512`, which conda-forge's
//! build sets, so a fixed DLL has no such compare. (#6027 also limits it
//! to the AVX-512 core types; a fixed build without NO_AVX512 keeps the
//! compare, and this check then says keep: read that one's disassembly.)
//! For each DLL (x86_64 only; the Library/bin/openblas.dll of a win-64
//! libopenblas package) this prints:
//!   - the `cmp <r/m32>, 0x68747541` in its code sections, the check
//!     (0.3.33 pthreads_h877e47f_0: 0; 0.3.34 pthreads_h952cde7_2: 11,
//!     as `objdump -d | grep -c 'cmp    $0x68747541'` counts them);
//!   - the RIP-relative stores to gotoblas_HASWELL's dgemm P and Q (the
//!     export plus 0x2F0 and 0x2F4), for the record: 1 in 0.3.33 (the
//!     default P 512, Q 128); 3 in 0.3.34 (that default, the block's
//!     P 512, Q 512, and P rounded to the kernel's unroll after it).
//! Exit 0 when no DLL has the compare: the pin may go, then kappa's
//! regression and the windows-latest openblas leg (OB-1). 1 when one has
//! it, 2 on a usage or format error. Reads the bytes only, runs nothing.
const std = @import("std");

const usage =
    \\usage: openblas_zen_check <openblas.dll>...
    \\  exit 0: no AuthenticAMD compare in any DLL (the win-64 pin may go);
    \\  1: a DLL has one (keep the pin); 2: usage or format error.
    \\
;

/// "Auth", the first four bytes of the CPUID vendor AuthenticAMD (ebx)
const auth: u32 = 0x68747541;
/// gotoblas_t: dgemm_p at +0x2F0, dgemm_q at +0x2F4 (OpenBLAS 0.3.33 and
/// 0.3.34, b15-blas F3)
const dgemm_pq: u32 = 0x2F0;

pub const Report = struct {
    auth_cmps: usize,
    /// null when the DLL exports no gotoblas_HASWELL
    haswell_pq_stores: ?usize,
};

pub fn main(init: std.process.Init) !u8 {
    const arena = init.arena.allocator();
    const io = init.io;
    const args = try init.minimal.args.toSlice(arena);
    if (args.len < 2) {
        std.debug.print("{s}", .{usage});
        return 2;
    }
    var found = false;
    for (args[1..]) |path| {
        const bytes = std.Io.Dir.cwd().readFileAlloc(io, path, arena, .limited(256 << 20)) catch |err| {
            std.debug.print("openblas-zen-check: cannot read {s} ({t})\n", .{ path, err });
            return 2;
        };
        const r = check(bytes) catch |err| {
            std.debug.print("openblas-zen-check: {s}: {s}\n", .{ path, describe(err) });
            return 2;
        };
        if (r.haswell_pq_stores) |n| {
            std.debug.print("{s}: {d} AuthenticAMD compare(s), {d} store(s) to gotoblas_HASWELL's dgemm P/Q\n", .{ path, r.auth_cmps, n });
        } else {
            std.debug.print("{s}: {d} AuthenticAMD compare(s), no gotoblas_HASWELL export\n", .{ path, r.auth_cmps });
        }
        if (r.auth_cmps > 0) found = true;
    }
    if (found) {
        std.debug.print("keep the win-64 pin: OpenBLAS's Zen 4/5 block is in this build (b14-openblas F1)\n", .{});
        return 1;
    }
    std.debug.print("no Zen 4/5 block: the win-64 pin may go (then kappa and the windows-latest openblas leg, b15-blas OB-1)\n", .{});
    return 0;
}

const FormatError = error{ NotPe, NotX86_64, Truncated };

fn describe(err: FormatError) []const u8 {
    return switch (err) {
        error.NotPe => "not a PE32+ file",
        error.NotX86_64 => "not an x86_64 DLL (the block is x86_64 code; win-arm64 needs no check)",
        error.Truncated => "truncated PE file",
    };
}

const Section = struct { va: u32, off: usize, raw: []const u8, exec: bool };

fn int(comptime T: type, b: []const u8, off: usize) FormatError!T {
    if (off + @sizeOf(T) > b.len) return error.Truncated;
    return std.mem.readInt(T, b[off..][0..@sizeOf(T)], .little);
}

/// Count the compares and the stores in a PE32+ x86_64 image's bytes.
pub fn check(b: []const u8) FormatError!Report {
    if (b.len < 0x40 or !std.mem.eql(u8, b[0..2], "MZ")) return error.NotPe;
    const pe: usize = try int(u32, b, 0x3C);
    if (pe + 24 > b.len or !std.mem.eql(u8, b[pe..][0..4], "PE\x00\x00")) return error.NotPe;
    if (try int(u16, b, pe + 4) != 0x8664) return error.NotX86_64;
    const nsec = try int(u16, b, pe + 6);
    const opt = pe + 24;
    const opt_size = try int(u16, b, pe + 20);
    if (try int(u16, b, opt) != 0x20B) return error.NotPe;
    const image_base = try int(u64, b, opt + 24);
    const export_rva = try int(u32, b, opt + 112);

    var secs_buf: [96]Section = undefined;
    if (nsec > secs_buf.len) return error.NotPe;
    const secs = secs_buf[0..nsec];
    const table = opt + opt_size;
    for (secs, 0..) |*s, i| {
        const h = table + i * 40;
        const raw_size = try int(u32, b, h + 16);
        const raw_off = try int(u32, b, h + 20);
        if (@as(usize, raw_off) + raw_size > b.len) return error.Truncated;
        s.* = .{
            .va = try int(u32, b, h + 12),
            .off = raw_off,
            .raw = b[raw_off..][0..raw_size],
            // IMAGE_SCN_CNT_CODE or IMAGE_SCN_MEM_EXECUTE
            .exec = (try int(u32, b, h + 36)) & 0x2000_0020 != 0,
        };
    }

    var cmps: usize = 0;
    for (secs) |s| {
        if (s.exec) cmps += countAuthCmps(s.raw);
    }
    const haswell = if (export_rva == 0) null else try exportRva(b, secs, export_rva, "gotoblas_HASWELL");
    var stores: ?usize = null;
    if (haswell) |rva| {
        const target = image_base + rva + dgemm_pq;
        var n: usize = 0;
        for (secs) |s| {
            if (s.exec) n += countRipStores(s.raw, image_base + s.va, target, 8);
        }
        stores = n;
    }
    return .{ .auth_cmps = cmps, .haswell_pq_stores = stores };
}

/// `cmp eax, imm32` (3D id) and `cmp r/m32, imm32` (81 /7 id, any
/// addressing form) whose immediate is "Auth".
pub fn countAuthCmps(code: []const u8) usize {
    var n: usize = 0;
    var i: usize = 0;
    while (i < code.len) : (i += 1) {
        const imm_at: usize = switch (code[i]) {
            0x3D => i + 1,
            0x81 => blk: {
                if (i + 1 >= code.len) break :blk code.len;
                const modrm = code[i + 1];
                if ((modrm >> 3) & 7 != 7) break :blk code.len;
                break :blk i + 2 + operandBytes(code, i + 1);
            },
            else => continue,
        };
        if (imm_at + 4 <= code.len and std.mem.readInt(u32, code[imm_at..][0..4], .little) == auth) n += 1;
    }
    return n;
}

/// The SIB and displacement bytes after a ModRM byte (64-bit addressing).
fn operandBytes(code: []const u8, modrm_at: usize) usize {
    const modrm = code[modrm_at];
    const mod = modrm >> 6;
    const rm = modrm & 7;
    if (mod == 3) return 0;
    var n: usize = 0;
    var base5 = rm == 5;
    if (rm == 4) {
        n += 1; // SIB
        base5 = modrm_at + 1 < code.len and code[modrm_at + 1] & 7 == 5;
    }
    return n + switch (mod) {
        0 => if (base5) @as(usize, 4) else 0,
        1 => 1,
        else => 4,
    };
}

/// RIP-relative stores that write into [target, target + len): `mov
/// [rip+d32], r32/r64` (89 /r) and `mov [rip+d32], imm32` (C7 /0), each
/// counted once. `base` is the code's address.
pub fn countRipStores(code: []const u8, base: u64, target: u64, len: u64) usize {
    var n: usize = 0;
    var i: usize = 0;
    while (i + 6 <= code.len) : (i += 1) {
        const op = code[i];
        if (op != 0x89 and op != 0xC7) continue;
        const modrm = code[i + 1];
        if (modrm & 0xC7 != 0x05) continue; // mod 00, rm 101: [rip+disp32]
        if (op == 0xC7 and (modrm >> 3) & 7 != 0) continue;
        const end = i + 6 + @as(usize, if (op == 0xC7) 4 else 0);
        if (end > code.len) continue;
        const disp: i32 = std.mem.readInt(i32, code[i + 2 ..][0..4], .little);
        // a REX.W (48-4F) before the opcode: 8 bytes, else 4
        const wide = i > 0 and code[i - 1] & 0xF8 == 0x48;
        const size: u64 = if (wide and op == 0x89) 8 else 4;
        const at = @as(i128, base + end) + disp;
        if (at < 0) continue;
        const addr: u64 = @intCast(at);
        if (addr < target + len and addr + size > target) n += 1;
    }
    return n;
}

/// The RVA of an exported name (the export directory at `dir_rva`).
fn exportRva(b: []const u8, secs: []const Section, dir_rva: u32, name: []const u8) FormatError!?u32 {
    const dir = try fileOffset(secs, dir_rva);
    const count = try int(u32, b, dir + 24);
    const funcs = try fileOffset(secs, try int(u32, b, dir + 28));
    const names = try fileOffset(secs, try int(u32, b, dir + 32));
    const ords = try fileOffset(secs, try int(u32, b, dir + 36));
    var i: usize = 0;
    while (i < count) : (i += 1) {
        const at = try fileOffset(secs, try int(u32, b, names + 4 * i));
        const got = std.mem.sliceTo(b[at..@min(b.len, at + 256)], 0);
        if (!std.mem.eql(u8, got, name)) continue;
        const ord = try int(u16, b, ords + 2 * i);
        return try int(u32, b, funcs + 4 * @as(usize, ord));
    }
    return null;
}

fn fileOffset(secs: []const Section, rva: u32) FormatError!usize {
    for (secs) |s| {
        if (rva >= s.va and rva - s.va < s.raw.len) return s.off + (rva - s.va);
    }
    return error.Truncated;
}

test "the compare in its encodings, and none elsewhere" {
    // cmp $0x68747541 with %ebx (as 0.3.34 has it), %eax (3D), [rip+d32]
    // and [rsp+8]; then two that are not: add %ebx (81 /0), and cmp %ebx
    // with another immediate ("Genu")
    const code = [_]u8{ 0x81, 0xFB, 0x41, 0x75, 0x74, 0x68 } ++
        [_]u8{ 0x3D, 0x41, 0x75, 0x74, 0x68 } ++
        [_]u8{ 0x81, 0x3D, 0x10, 0x00, 0x00, 0x00, 0x41, 0x75, 0x74, 0x68 } ++
        [_]u8{ 0x81, 0x7C, 0x24, 0x08, 0x41, 0x75, 0x74, 0x68 } ++
        [_]u8{ 0x81, 0xC3, 0x41, 0x75, 0x74, 0x68 } ++
        [_]u8{ 0x81, 0xFB, 0x47, 0x65, 0x6E, 0x75 };
    try std.testing.expectEqual(@as(usize, 4), countAuthCmps(&code));
    try std.testing.expectEqual(@as(usize, 0), countAuthCmps(&[_]u8{ 0x81, 0xFB, 0x41, 0x75 }));
}

test "RIP-relative stores into a field" {
    // at 0x1000: mov %rax,0x10(%rip) (48 89 05, ends 0x1007, writes 0x1017..);
    // at 0x1007: movl $0x200,0x10(%rip) (C7 05, ends 0x1011, writes 0x1021);
    // at 0x1011: mov %eax,0x100(%rip) (89 05, elsewhere)
    const code = [_]u8{ 0x48, 0x89, 0x05, 0x10, 0x00, 0x00, 0x00 } ++
        [_]u8{ 0xC7, 0x05, 0x10, 0x00, 0x00, 0x00, 0x00, 0x02, 0x00, 0x00 } ++
        [_]u8{ 0x89, 0x05, 0x00, 0x01, 0x00, 0x00 };
    try std.testing.expectEqual(@as(usize, 1), countRipStores(&code, 0x1000, 0x1017, 8));
    try std.testing.expectEqual(@as(usize, 1), countRipStores(&code, 0x1000, 0x1021, 4));
    try std.testing.expectEqual(@as(usize, 2), countRipStores(&code, 0x1000, 0x1017, 0x10));
    try std.testing.expectEqual(@as(usize, 0), countRipStores(&code, 0x1000, 0x2000, 8));
}

test "not a PE file, or not x86_64" {
    try std.testing.expectError(error.NotPe, check("hello"));
    var img: [0x100]u8 = @splat(0);
    img[0] = 'M';
    img[1] = 'Z';
    img[0x3C] = 0x40;
    @memcpy(img[0x40..0x44], "PE\x00\x00");
    img[0x44] = 0x64; // IMAGE_FILE_MACHINE_ARM64 (0xAA64)
    img[0x45] = 0xAA;
    try std.testing.expectError(error.NotX86_64, check(&img));
}
