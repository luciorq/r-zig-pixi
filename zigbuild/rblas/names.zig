//! The names libRblas (Rblas.dll) exports, with their C types (b16 T7,
//! B16-D35; menu 11 a): R 4.6.2's src/extra/blas/Rblas.def (76) plus
//! `dsdot_`, which builds 11-15 exported too. Each type is R_ext/BLAS.h's
//! declaration (lsame_, dgemmtr_, zgemmtr_ and dsdot_ from their Fortran),
//! with every CHARACTER argument's hidden length (FC_LEN_T, size_t) at the
//! end, as flang passes it. build.zig checks the set against Rblas.def and
//! writes each library's export list from `list`; dispatch.zig wraps each.
pub const Complex = extern struct { re: f64, im: f64 };

pub const dasum_ = fn (n: *const c_int, dx: [*]const f64, incx: *const c_int) callconv(.c) f64;
pub const daxpy_ = fn (n: *const c_int, da: [*]const f64, dx: [*]const f64, incx: *const c_int, dy: [*]f64, incy: *const c_int) callconv(.c) void;
pub const dcabs1_ = fn (z: [*]const Complex) callconv(.c) f64;
pub const dcopy_ = fn (n: *const c_int, dx: [*]const f64, incx: *const c_int, dy: [*]f64, incy: *const c_int) callconv(.c) void;
pub const ddot_ = fn (n: *const c_int, dx: [*]const f64, incx: *const c_int, dy: [*]const f64, incy: *const c_int) callconv(.c) f64;
pub const dgbmv_ = fn (trans: [*]const u8, m: *const c_int, n: *const c_int, kl: *const c_int, ku: *const c_int, alpha: [*]const f64, a: [*]const f64, lda: *const c_int, x: [*]const f64, incx: *const c_int, beta: [*]const f64, y: [*]f64, incy: *const c_int, trans_len: usize) callconv(.c) void;
pub const dgemm_ = fn (transa: [*]const u8, transb: [*]const u8, m: *const c_int, n: *const c_int, k: *const c_int, alpha: [*]const f64, a: [*]const f64, lda: *const c_int, b: [*]const f64, ldb: *const c_int, beta: [*]const f64, c: [*]f64, ldc: *const c_int, transa_len: usize, transb_len: usize) callconv(.c) void;
pub const dgemmtr_ = fn (uplo: [*]const u8, transa: [*]const u8, transb: [*]const u8, n: *const c_int, k: *const c_int, alpha: [*]const f64, a: [*]const f64, lda: *const c_int, b: [*]const f64, ldb: *const c_int, beta: [*]const f64, c: [*]f64, ldc: *const c_int, uplo_len: usize, transa_len: usize, transb_len: usize) callconv(.c) void;
pub const dgemv_ = fn (trans: [*]const u8, m: *const c_int, n: *const c_int, alpha: [*]const f64, a: [*]const f64, lda: *const c_int, x: [*]const f64, incx: *const c_int, beta: [*]const f64, y: [*]f64, incy: *const c_int, trans_len: usize) callconv(.c) void;
pub const dger_ = fn (m: *const c_int, n: *const c_int, alpha: [*]const f64, x: [*]const f64, incx: *const c_int, y: [*]const f64, incy: *const c_int, a: [*]f64, lda: *const c_int) callconv(.c) void;
pub const dnrm2_ = fn (n: *const c_int, dx: [*]const f64, incx: *const c_int) callconv(.c) f64;
pub const drot_ = fn (n: *const c_int, dx: [*]f64, incx: *const c_int, dy: [*]f64, incy: *const c_int, c: [*]const f64, s: [*]const f64) callconv(.c) void;
pub const drotg_ = fn (a: [*]const f64, b: [*]const f64, c: [*]f64, s: [*]f64) callconv(.c) void;
pub const drotm_ = fn (n: *const c_int, dx: [*]f64, incx: *const c_int, dy: [*]f64, incy: *const c_int, dparam: [*]const f64) callconv(.c) void;
pub const drotmg_ = fn (dd1: [*]const f64, dd2: [*]const f64, dx1: [*]const f64, dy1: [*]const f64, param: [*]f64) callconv(.c) void;
pub const dsbmv_ = fn (uplo: [*]const u8, n: *const c_int, k: *const c_int, alpha: [*]const f64, a: [*]const f64, lda: *const c_int, x: [*]const f64, incx: *const c_int, beta: [*]const f64, y: [*]f64, incy: *const c_int, uplo_len: usize) callconv(.c) void;
pub const dscal_ = fn (n: *const c_int, alpha: [*]const f64, dx: [*]f64, incx: *const c_int) callconv(.c) void;
pub const dsdot_ = fn (n: *const c_int, sx: [*]const f32, incx: *const c_int, sy: [*]const f32, incy: *const c_int) callconv(.c) f64;
pub const dspmv_ = fn (uplo: [*]const u8, n: *const c_int, alpha: [*]const f64, ap: [*]const f64, x: [*]const f64, incx: *const c_int, beta: [*]const f64, y: [*]f64, incy: *const c_int, uplo_len: usize) callconv(.c) void;
pub const dspr2_ = fn (uplo: [*]const u8, n: *const c_int, alpha: [*]const f64, x: [*]const f64, incx: *const c_int, y: [*]const f64, incy: *const c_int, ap: [*]f64, uplo_len: usize) callconv(.c) void;
pub const dspr_ = fn (uplo: [*]const u8, n: *const c_int, alpha: [*]const f64, x: [*]const f64, incx: *const c_int, ap: [*]f64, uplo_len: usize) callconv(.c) void;
pub const dswap_ = fn (n: *const c_int, dx: [*]f64, incx: *const c_int, dy: [*]f64, incy: *const c_int) callconv(.c) void;
pub const dsymm_ = fn (side: [*]const u8, uplo: [*]const u8, m: *const c_int, n: *const c_int, alpha: [*]const f64, a: [*]const f64, lda: *const c_int, b: [*]const f64, ldb: *const c_int, beta: [*]const f64, c: [*]f64, ldc: *const c_int, side_len: usize, uplo_len: usize) callconv(.c) void;
pub const dsymv_ = fn (uplo: [*]const u8, n: *const c_int, alpha: [*]const f64, a: [*]const f64, lda: *const c_int, x: [*]const f64, incx: *const c_int, beta: [*]const f64, y: [*]f64, incy: *const c_int, uplo_len: usize) callconv(.c) void;
pub const dsyr2_ = fn (uplo: [*]const u8, n: *const c_int, alpha: [*]const f64, x: [*]const f64, incx: *const c_int, y: [*]const f64, incy: *const c_int, a: [*]f64, lda: *const c_int, uplo_len: usize) callconv(.c) void;
pub const dsyr2k_ = fn (uplo: [*]const u8, trans: [*]const u8, n: *const c_int, k: *const c_int, alpha: [*]const f64, a: [*]const f64, lda: *const c_int, b: [*]const f64, ldb: *const c_int, beta: [*]const f64, c: [*]f64, ldc: *const c_int, uplo_len: usize, trans_len: usize) callconv(.c) void;
pub const dsyr_ = fn (uplo: [*]const u8, n: *const c_int, alpha: [*]const f64, x: [*]const f64, incx: *const c_int, a: [*]f64, lda: *const c_int, uplo_len: usize) callconv(.c) void;
pub const dsyrk_ = fn (uplo: [*]const u8, trans: [*]const u8, n: *const c_int, k: *const c_int, alpha: [*]const f64, a: [*]const f64, lda: *const c_int, beta: [*]const f64, c: [*]f64, ldc: *const c_int, uplo_len: usize, trans_len: usize) callconv(.c) void;
pub const dtbmv_ = fn (uplo: [*]const u8, trans: [*]const u8, diag: [*]const u8, n: *const c_int, k: *const c_int, a: [*]const f64, lda: *const c_int, x: [*]f64, incx: *const c_int, uplo_len: usize, trans_len: usize, diag_len: usize) callconv(.c) void;
pub const dtbsv_ = fn (uplo: [*]const u8, trans: [*]const u8, diag: [*]const u8, n: *const c_int, k: *const c_int, a: [*]const f64, lda: *const c_int, x: [*]f64, incx: *const c_int, uplo_len: usize, trans_len: usize, diag_len: usize) callconv(.c) void;
pub const dtpmv_ = fn (uplo: [*]const u8, trans: [*]const u8, diag: [*]const u8, n: *const c_int, ap: [*]const f64, x: [*]f64, incx: *const c_int, uplo_len: usize, trans_len: usize, diag_len: usize) callconv(.c) void;
pub const dtpsv_ = fn (uplo: [*]const u8, trans: [*]const u8, diag: [*]const u8, n: *const c_int, ap: [*]const f64, x: [*]f64, incx: *const c_int, uplo_len: usize, trans_len: usize, diag_len: usize) callconv(.c) void;
pub const dtrmm_ = fn (side: [*]const u8, uplo: [*]const u8, transa: [*]const u8, diag: [*]const u8, m: *const c_int, n: *const c_int, alpha: [*]const f64, a: [*]const f64, lda: *const c_int, b: [*]f64, ldb: *const c_int, side_len: usize, uplo_len: usize, transa_len: usize, diag_len: usize) callconv(.c) void;
pub const dtrmv_ = fn (uplo: [*]const u8, trans: [*]const u8, diag: [*]const u8, n: *const c_int, a: [*]const f64, lda: *const c_int, x: [*]f64, incx: *const c_int, uplo_len: usize, trans_len: usize, diag_len: usize) callconv(.c) void;
pub const dtrsm_ = fn (side: [*]const u8, uplo: [*]const u8, transa: [*]const u8, diag: [*]const u8, m: *const c_int, n: *const c_int, alpha: [*]const f64, a: [*]const f64, lda: *const c_int, b: [*]f64, ldb: *const c_int, side_len: usize, uplo_len: usize, transa_len: usize, diag_len: usize) callconv(.c) void;
pub const dtrsv_ = fn (uplo: [*]const u8, trans: [*]const u8, diag: [*]const u8, n: *const c_int, a: [*]const f64, lda: *const c_int, x: [*]f64, incx: *const c_int, uplo_len: usize, trans_len: usize, diag_len: usize) callconv(.c) void;
pub const dzasum_ = fn (n: *const c_int, zx: [*]const Complex, incx: *const c_int) callconv(.c) f64;
pub const dznrm2_ = fn (n: *const c_int, x: [*]const Complex, incx: *const c_int) callconv(.c) f64;
pub const idamax_ = fn (n: *const c_int, dx: [*]const f64, incx: *const c_int) callconv(.c) c_int;
pub const izamax_ = fn (n: *const c_int, zx: [*]const Complex, incx: *const c_int) callconv(.c) c_int;
pub const lsame_ = fn (ca: [*]const u8, cb: [*]const u8, ca_len: usize, cb_len: usize) callconv(.c) c_int;
pub const zaxpy_ = fn (n: *const c_int, za: [*]const Complex, zx: [*]const Complex, incx: *const c_int, zy: [*]const Complex, incy: *const c_int) callconv(.c) void;
pub const zcopy_ = fn (n: *const c_int, zx: [*]const Complex, incx: *const c_int, zy: [*]const Complex, incy: *const c_int) callconv(.c) void;
pub const zdotc_ = fn (n: *const c_int, zx: [*]const Complex, incx: *const c_int, zy: [*]const Complex, incy: *const c_int) callconv(.c) Complex;
pub const zdotu_ = fn (n: *const c_int, zx: [*]const Complex, incx: *const c_int, zy: [*]const Complex, incy: *const c_int) callconv(.c) Complex;
pub const zdrot_ = fn (n: *const c_int, zx: [*]const Complex, incx: *const c_int, zy: [*]Complex, incy: *const c_int, c: [*]const f64, s: [*]const f64) callconv(.c) void;
pub const zdscal_ = fn (n: *const c_int, da: [*]const f64, zx: [*]Complex, incx: *const c_int) callconv(.c) void;
pub const zgbmv_ = fn (trans: [*]const u8, m: *c_int, n: *c_int, kl: *c_int, ku: *c_int, alpha: [*]Complex, a: [*]Complex, lda: *c_int, x: [*]Complex, incx: *c_int, beta: [*]Complex, y: [*]Complex, incy: *c_int, trans_len: usize) callconv(.c) void;
pub const zgemm_ = fn (transa: [*]const u8, transb: [*]const u8, m: *const c_int, n: *const c_int, k: *const c_int, alpha: [*]const Complex, a: [*]const Complex, lda: *const c_int, b: [*]const Complex, ldb: *const c_int, beta: [*]const Complex, c: [*]Complex, ldc: *const c_int, transa_len: usize, transb_len: usize) callconv(.c) void;
pub const zgemmtr_ = fn (uplo: [*]const u8, transa: [*]const u8, transb: [*]const u8, n: *const c_int, k: *const c_int, alpha: [*]const Complex, a: [*]const Complex, lda: *const c_int, b: [*]const Complex, ldb: *const c_int, beta: [*]const Complex, c: [*]Complex, ldc: *const c_int, uplo_len: usize, transa_len: usize, transb_len: usize) callconv(.c) void;
pub const zgemv_ = fn (trans: [*]const u8, m: *const c_int, n: *const c_int, alpha: [*]const Complex, a: [*]const Complex, lda: *const c_int, x: [*]const Complex, incx: *const c_int, beta: [*]const Complex, y: [*]Complex, incy: *const c_int, trans_len: usize) callconv(.c) void;
pub const zgerc_ = fn (m: *const c_int, n: *const c_int, alpha: [*]const Complex, x: [*]const Complex, incx: *const c_int, y: [*]const Complex, incy: *const c_int, a: [*]Complex, lda: *const c_int) callconv(.c) void;
pub const zgeru_ = fn (m: *const c_int, n: *const c_int, alpha: [*]const Complex, x: [*]const Complex, incx: *const c_int, y: [*]const Complex, incy: *const c_int, a: [*]Complex, lda: *const c_int) callconv(.c) void;
pub const zhbmv_ = fn (uplo: [*]const u8, n: *const c_int, k: *const c_int, alpha: [*]const Complex, a: [*]const Complex, lda: *const c_int, x: [*]const Complex, incx: *const c_int, beta: [*]const Complex, y: [*]Complex, incy: *const c_int, uplo_len: usize) callconv(.c) void;
pub const zhemm_ = fn (side: [*]const u8, uplo: [*]const u8, m: *const c_int, n: *const c_int, alpha: [*]const Complex, a: [*]const Complex, lda: *const c_int, b: [*]const Complex, ldb: *const c_int, beta: [*]const Complex, c: [*]Complex, ldc: *const c_int, side_len: usize, uplo_len: usize) callconv(.c) void;
pub const zhemv_ = fn (uplo: [*]const u8, n: *const c_int, alpha: [*]const Complex, a: [*]const Complex, lda: *const c_int, x: [*]const Complex, incx: *const c_int, beta: [*]const Complex, y: [*]Complex, incy: *const c_int, uplo_len: usize) callconv(.c) void;
pub const zher2_ = fn (uplo: [*]const u8, n: *const c_int, alpha: [*]const Complex, x: [*]const Complex, incx: *const c_int, y: [*]const Complex, incy: *const c_int, a: [*]Complex, lda: *const c_int, uplo_len: usize) callconv(.c) void;
pub const zher2k_ = fn (uplo: [*]const u8, trans: [*]const u8, n: *const c_int, k: *const c_int, alpha: [*]const Complex, a: [*]const Complex, lda: *const c_int, b: [*]const Complex, ldb: *const c_int, beta: [*]const f64, c: [*]Complex, ldc: *const c_int, uplo_len: usize, trans_len: usize) callconv(.c) void;
pub const zher_ = fn (uplo: [*]const u8, n: *const c_int, alpha: [*]const f64, x: [*]const Complex, incx: *const c_int, a: [*]Complex, lda: *const c_int, uplo_len: usize) callconv(.c) void;
pub const zherk_ = fn (uplo: [*]const u8, trans: [*]const u8, n: *const c_int, k: *const c_int, alpha: [*]const f64, a: [*]const Complex, lda: *const c_int, beta: [*]const f64, c: [*]Complex, ldc: *const c_int, uplo_len: usize, trans_len: usize) callconv(.c) void;
pub const zhpmv_ = fn (uplo: [*]const u8, n: *const c_int, alpha: [*]const Complex, ap: [*]const Complex, x: [*]const Complex, incx: *const c_int, beta: [*]const Complex, y: [*]Complex, incy: *const c_int, uplo_len: usize) callconv(.c) void;
pub const zhpr2_ = fn (uplo: [*]const u8, n: *const c_int, alpha: [*]const Complex, x: [*]const Complex, incx: *const c_int, y: [*]const Complex, incy: *const c_int, ap: [*]Complex, uplo_len: usize) callconv(.c) void;
pub const zhpr_ = fn (uplo: [*]const u8, n: *const c_int, alpha: [*]const f64, x: [*]const Complex, incx: *const c_int, ap: [*]Complex, uplo_len: usize) callconv(.c) void;
pub const zrotg_ = fn (ca: [*]const Complex, cb: [*]const Complex, c: [*]f64, s: [*]Complex) callconv(.c) void;
pub const zscal_ = fn (n: *const c_int, za: [*]const Complex, zx: [*]Complex, incx: *const c_int) callconv(.c) void;
pub const zswap_ = fn (n: *const c_int, zx: [*]Complex, incx: *const c_int, zy: [*]Complex, incy: *const c_int) callconv(.c) void;
pub const zsymm_ = fn (side: [*]const u8, uplo: [*]const u8, m: *const c_int, n: *const c_int, alpha: [*]const Complex, a: [*]const Complex, lda: *const c_int, b: [*]const Complex, ldb: *const c_int, beta: [*]const Complex, c: [*]Complex, ldc: *const c_int, side_len: usize, uplo_len: usize) callconv(.c) void;
pub const zsyr2k_ = fn (uplo: [*]const u8, trans: [*]const u8, n: *c_int, k: *c_int, alpha: [*]Complex, a: [*]Complex, lda: *c_int, b: [*]Complex, ldb: *c_int, beta: [*]Complex, c: [*]Complex, ldc: *c_int, uplo_len: usize, trans_len: usize) callconv(.c) void;
pub const zsyrk_ = fn (uplo: [*]const u8, trans: [*]const u8, n: *const c_int, k: *const c_int, alpha: [*]const Complex, a: [*]const Complex, lda: *const c_int, beta: [*]const Complex, c: [*]Complex, ldc: *const c_int, uplo_len: usize, trans_len: usize) callconv(.c) void;
pub const ztbmv_ = fn (uplo: [*]const u8, trans: [*]const u8, diag: [*]const u8, n: *const c_int, k: *const c_int, a: [*]const Complex, lda: *const c_int, x: [*]Complex, incx: *const c_int, uplo_len: usize, trans_len: usize, diag_len: usize) callconv(.c) void;
pub const ztbsv_ = fn (uplo: [*]const u8, trans: [*]const u8, diag: [*]const u8, n: *const c_int, k: *const c_int, a: [*]const Complex, lda: *const c_int, x: [*]Complex, incx: *const c_int, uplo_len: usize, trans_len: usize, diag_len: usize) callconv(.c) void;
pub const ztpmv_ = fn (uplo: [*]const u8, trans: [*]const u8, diag: [*]const u8, n: *const c_int, ap: [*]const Complex, x: [*]Complex, incx: *const c_int, uplo_len: usize, trans_len: usize, diag_len: usize) callconv(.c) void;
pub const ztpsv_ = fn (uplo: [*]const u8, trans: [*]const u8, diag: [*]const u8, n: *const c_int, ap: [*]const Complex, x: [*]Complex, incx: *const c_int, uplo_len: usize, trans_len: usize, diag_len: usize) callconv(.c) void;
pub const ztrmm_ = fn (side: [*]const u8, uplo: [*]const u8, transa: [*]const u8, diag: [*]const u8, m: *const c_int, n: *const c_int, alpha: [*]const Complex, a: [*]const Complex, lda: *const c_int, b: [*]Complex, ldb: *const c_int, side_len: usize, uplo_len: usize, transa_len: usize, diag_len: usize) callconv(.c) void;
pub const ztrmv_ = fn (uplo: [*]const u8, trans: [*]const u8, diag: [*]const u8, n: *const c_int, a: [*]const Complex, lda: *const c_int, x: [*]Complex, incx: *const c_int, uplo_len: usize, trans_len: usize, diag_len: usize) callconv(.c) void;
pub const ztrsm_ = fn (side: [*]const u8, uplo: [*]const u8, transa: [*]const u8, diag: [*]const u8, m: *c_int, n: *c_int, alpha: [*]Complex, a: [*]Complex, lda: *c_int, b: [*]Complex, ldb: *c_int, side_len: usize, uplo_len: usize, transa_len: usize, diag_len: usize) callconv(.c) void;
pub const ztrsv_ = fn (uplo: [*]const u8, trans: [*]const u8, diag: [*]const u8, n: *const c_int, a: [*]const Complex, lda: *const c_int, x: [*]Complex, incx: *const c_int, uplo_len: usize, trans_len: usize, diag_len: usize) callconv(.c) void;

pub const Entry = struct { name: [:0]const u8, F: type };

/// Sorted by name.
pub const list = [_]Entry{
    .{ .name = "dasum_", .F = dasum_ },
    .{ .name = "daxpy_", .F = daxpy_ },
    .{ .name = "dcabs1_", .F = dcabs1_ },
    .{ .name = "dcopy_", .F = dcopy_ },
    .{ .name = "ddot_", .F = ddot_ },
    .{ .name = "dgbmv_", .F = dgbmv_ },
    .{ .name = "dgemm_", .F = dgemm_ },
    .{ .name = "dgemmtr_", .F = dgemmtr_ },
    .{ .name = "dgemv_", .F = dgemv_ },
    .{ .name = "dger_", .F = dger_ },
    .{ .name = "dnrm2_", .F = dnrm2_ },
    .{ .name = "drot_", .F = drot_ },
    .{ .name = "drotg_", .F = drotg_ },
    .{ .name = "drotm_", .F = drotm_ },
    .{ .name = "drotmg_", .F = drotmg_ },
    .{ .name = "dsbmv_", .F = dsbmv_ },
    .{ .name = "dscal_", .F = dscal_ },
    .{ .name = "dsdot_", .F = dsdot_ },
    .{ .name = "dspmv_", .F = dspmv_ },
    .{ .name = "dspr2_", .F = dspr2_ },
    .{ .name = "dspr_", .F = dspr_ },
    .{ .name = "dswap_", .F = dswap_ },
    .{ .name = "dsymm_", .F = dsymm_ },
    .{ .name = "dsymv_", .F = dsymv_ },
    .{ .name = "dsyr2_", .F = dsyr2_ },
    .{ .name = "dsyr2k_", .F = dsyr2k_ },
    .{ .name = "dsyr_", .F = dsyr_ },
    .{ .name = "dsyrk_", .F = dsyrk_ },
    .{ .name = "dtbmv_", .F = dtbmv_ },
    .{ .name = "dtbsv_", .F = dtbsv_ },
    .{ .name = "dtpmv_", .F = dtpmv_ },
    .{ .name = "dtpsv_", .F = dtpsv_ },
    .{ .name = "dtrmm_", .F = dtrmm_ },
    .{ .name = "dtrmv_", .F = dtrmv_ },
    .{ .name = "dtrsm_", .F = dtrsm_ },
    .{ .name = "dtrsv_", .F = dtrsv_ },
    .{ .name = "dzasum_", .F = dzasum_ },
    .{ .name = "dznrm2_", .F = dznrm2_ },
    .{ .name = "idamax_", .F = idamax_ },
    .{ .name = "izamax_", .F = izamax_ },
    .{ .name = "lsame_", .F = lsame_ },
    .{ .name = "zaxpy_", .F = zaxpy_ },
    .{ .name = "zcopy_", .F = zcopy_ },
    .{ .name = "zdotc_", .F = zdotc_ },
    .{ .name = "zdotu_", .F = zdotu_ },
    .{ .name = "zdrot_", .F = zdrot_ },
    .{ .name = "zdscal_", .F = zdscal_ },
    .{ .name = "zgbmv_", .F = zgbmv_ },
    .{ .name = "zgemm_", .F = zgemm_ },
    .{ .name = "zgemmtr_", .F = zgemmtr_ },
    .{ .name = "zgemv_", .F = zgemv_ },
    .{ .name = "zgerc_", .F = zgerc_ },
    .{ .name = "zgeru_", .F = zgeru_ },
    .{ .name = "zhbmv_", .F = zhbmv_ },
    .{ .name = "zhemm_", .F = zhemm_ },
    .{ .name = "zhemv_", .F = zhemv_ },
    .{ .name = "zher2_", .F = zher2_ },
    .{ .name = "zher2k_", .F = zher2k_ },
    .{ .name = "zher_", .F = zher_ },
    .{ .name = "zherk_", .F = zherk_ },
    .{ .name = "zhpmv_", .F = zhpmv_ },
    .{ .name = "zhpr2_", .F = zhpr2_ },
    .{ .name = "zhpr_", .F = zhpr_ },
    .{ .name = "zrotg_", .F = zrotg_ },
    .{ .name = "zscal_", .F = zscal_ },
    .{ .name = "zswap_", .F = zswap_ },
    .{ .name = "zsymm_", .F = zsymm_ },
    .{ .name = "zsyr2k_", .F = zsyr2k_ },
    .{ .name = "zsyrk_", .F = zsyrk_ },
    .{ .name = "ztbmv_", .F = ztbmv_ },
    .{ .name = "ztbsv_", .F = ztbsv_ },
    .{ .name = "ztpmv_", .F = ztpmv_ },
    .{ .name = "ztpsv_", .F = ztpsv_ },
    .{ .name = "ztrmm_", .F = ztrmm_ },
    .{ .name = "ztrmv_", .F = ztrmv_ },
    .{ .name = "ztrsm_", .F = ztrsm_ },
    .{ .name = "ztrsv_", .F = ztrsv_ },
};

/// The extra export of the dispatcher: what serves the BLAS (dispatch.zig).
pub const provider_fn = "r_zig_blas_provider";
