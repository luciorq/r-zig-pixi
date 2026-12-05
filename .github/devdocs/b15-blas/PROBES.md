# b15-blas: the probe programs behind F18, F19, F21 and F22

The short programs this lane's findings rest on, kept here so that the
findings can be rerun from the repository (the review's L6). No task or
workflow builds or runs them (D1: a diagnostic of one upstream bug, or a
one-off check, lives outside the build). The drivers that only moved
files between hosts, held kappa's lock or collected logs, and the logs
themselves, stayed in the wave's shared scratch (`b15/lanes/blas/` on
gamma), which is not kept after build 15; what each run showed is in
PLAN.md's findings and test tables.

| program | finding | host | how it ran |
|---|---|---|---|
| `ob5-forwarder-build.zig` | F18 | delta | saved as `build.zig` in an empty directory: `zig build -Dtarget=aarch64-windows-gnu -Dlibdir=<openblas-0.3.34-pthreads_h2a8e138_2>/Library/lib -Drdef=<R-4.6.2>/src/extra/blas/Rblas.def --prefix out`, with conda-forge zig and with upstream zig (`pixi run fetch-zig`); then `llvm-readobj --file-headers --coff-exports` and `llvm-objdump -p` on the Rblas.dll, `llvm-nm` on `out/lib/libRblas.dll.a` |
| `ob9-si.R` | F19 | kappa | `Rscript.exe ob9-si.R` with each tree's `bin\x64\Rscript.exe`, and with a copy of each tree under a non-ASCII directory |
| `poke.zig` and `ob3.ps1` | F21 | delta, kappa | `zig build-lib -dynamic -target x86_64-windows-gnu -O ReleaseSmall poke.zig` on delta; on kappa `ob3.ps1` (Windows PowerShell) with poke.dll and openblas-0.3.34.dll (from `libopenblas-0.3.34-pthreads_h952cde7_2`) in `<Root>\ob3`, after `pixi run -e openblas build` |
| `ob8.sh` | F22 | omicron (osx-arm64, and osx-64 under Rosetta) | `pixi run bash ob8.sh` from the project root, after both flavors' `build` and compile trees (`pixi run compile-tree`; `pixi run -e openblas contract` makes the openblas one) |

## ob5-forwarder-build.zig (F18)

build.zig's `winBlasForwarder` (the openblas flavor's Rblas.dll), copied
for one target, built against a given `Library/lib` and R's Rblas.def.

```zig
//! b15-blas OB-5 pre-check: build.zig's winBlasForwarder (Rblas.dll of the
//! openblas flavor), replicated for one target, against a given
//! Library dir (lib/openblas.lib) and R's Rblas.def.
const std = @import("std");
pub fn build(b: *std.Build) !void {
    const io = b.graph.io;
    const target = b.standardTargetOptions(.{});
    const lib_dir = b.option([]const u8, "libdir", "the Library/lib holding openblas.lib") orelse return error.NoLibDir;
    const rdef_path = b.option([]const u8, "rdef", "R's src/extra/blas/Rblas.def") orelse return error.NoRdef;
    const dll = "openblas";
    const rdef = try std.Io.Dir.cwd().readFileAlloc(io, rdef_path, b.allocator, .limited(64 * 1024));
    var def: std.ArrayList(u8) = .empty;
    var plain: std.ArrayList(u8) = .empty;
    try def.appendSlice(b.allocator, "LIBRARY Rblas.dll\nEXPORTS\n");
    try plain.appendSlice(b.allocator, "LIBRARY Rblas.dll\nEXPORTS\n");
    var lines = std.mem.tokenizeAny(u8, rdef, "\r\n");
    var n: usize = 0;
    while (lines.next()) |line| {
        const name = std.mem.trim(u8, line, " \t");
        if (name.len == 0 or std.mem.startsWith(u8, name, "LIBRARY") or std.mem.eql(u8, name, "EXPORTS") or name[0] == ';') continue;
        try def.print(b.allocator, " {s} = {s}.{s}\n", .{ name, dll, name });
        try plain.print(b.allocator, " {s}\n", .{name});
        n += 1;
    }
    if (n == 0) return error.EmptyRblasDef;
    const wf = b.addWriteFiles();
    const def_file = wf.add("Rblas.def", def.items);
    const mod = b.createModule(.{ .target = target, .optimize = .ReleaseSafe, .link_libc = true, .pic = true, .sanitize_c = .off });
    mod.addLibraryPath(.{ .cwd_relative = lib_dir });
    mod.root_source_file = wf.add("blas_forward.zig",
        \\extern fn openblas_get_config() callconv(.c) [*:0]const u8;
        \\export const r_zig_blas_provider: *const fn () callconv(.c) [*:0]const u8 = &openblas_get_config;
        \\
    );
    mod.linkSystemLibrary("openblas", .{ .use_pkg_config = .no, .needed = true });
    mod.addCSourceFile(.{ .file = wf.add("no_crt_exports.c",
        \\__asm__(".section .drectve,\"yni\"\n\t.ascii \" -exclude-symbols:atexit\"\n\t.text");
        \\
    ), .flags = &.{} });
    const lib = b.addLibrary(.{ .linkage = .dynamic, .name = "Rblas", .root_module = mod });
    lib.win32_module_definition = def_file;
    def_file.addStepDependencies(&lib.step);
    b.installArtifact(lib);
    const machine = if (target.result.cpu.arch == .aarch64) "arm64" else "i386:x86-64";
    const run = b.addSystemCommand(&.{ b.graph.zig_exe, "dlltool", "-m", machine, "-D", "Rblas.dll", "-d" });
    run.addFileArg(wf.add("Rblas-imports.def", plain.items));
    run.addArg("-l");
    const implib = run.addOutputFileArg("libRblas.dll.a");
    b.getInstallStep().dependOn(&b.addInstallFile(implib, "lib/libRblas.dll.a").step);
    b.getInstallStep().dependOn(&b.addInstallFile(def_file, "Rblas.def").step);
}
```


## ob9-si.R (F19)

Patch 0019's names: `sessionInfo()`, `extSoftVersion()["BLAS"]` and
`La_library()` agree, name files in `R.home("bin")`, with forward
slashes.

```r
## b15-blas OB-9 on kappa: patch 0019's BLAS and LAPACK names
si <- sessionInfo()
es <- extSoftVersion()[["BLAS"]]
la <- La_library()
cat("R.home():", R.home(), "\nBLAS:", si$BLAS, "\nLAPACK:", si$LAPACK, "\n")
cat("encodings:", Encoding(si$BLAS), Encoding(si$LAPACK), "\n")
print(si)
bin <- normalizePath(R.home("bin"), "/")
stopifnot(identical(es, si$BLAS), identical(la, si$LAPACK),
          file.exists(si$BLAS), file.exists(si$LAPACK),
          identical(normalizePath(dirname(si$BLAS), "/"), bin),
          identical(normalizePath(dirname(si$LAPACK), "/"), bin),
          !grepl(intToUtf8(92L), si$BLAS, fixed = TRUE))
cat("OB9 OK\n")
```


## poke.zig (F21)

Sets dgemm Q of an OpenBLAS core table after load, as 0.3.34's Zen 4/5
block does on AMD (F3's offsets: P at +0x2F0, Q at +0x2F4 of
`gotoblas_t`).

```zig
//! b15-blas OB-3 (diagnostic, scratch only): force OpenBLAS 0.3.34's Zen 4/5
//! dgemm blocking on an Intel CPU. Loaded by R's dyn.load("poke.dll"), whose
//! R_init_poke sets dgemm_q (gotoblas_t +0x2F4) of the table named by
//! POKE_TABLE (default gotoblas_HASWELL) to POKE_Q (default 512), as the
//! block does on AMD (b14-openblas F1, b15-blas F3), and prints the old
//! value and whether OpenBLAS's `gotoblas` points at that table.
const std = @import("std");

extern "kernel32" fn GetModuleHandleA(name: ?[*:0]const u8) callconv(.winapi) ?*anyopaque;
extern "kernel32" fn GetProcAddress(h: *anyopaque, name: [*:0]const u8) callconv(.winapi) ?*anyopaque;
extern "kernel32" fn GetEnvironmentVariableA(name: [*:0]const u8, buf: [*]u8, size: u32) callconv(.winapi) u32;
extern "kernel32" fn GetStdHandle(n: u32) callconv(.winapi) ?*anyopaque;
extern "kernel32" fn SetErrorMode(mode: u32) callconv(.winapi) u32;
extern "kernel32" fn WriteFile(h: ?*anyopaque, buf: [*]const u8, n: u32, written: ?*u32, ov: ?*anyopaque) callconv(.winapi) i32;

const dgemm_q_off = 0x2F4;

fn say(comptime fmt: []const u8, args: anytype) void {
    var buf: [512]u8 = undefined;
    const s = std.fmt.bufPrint(&buf, fmt ++ "\n", args) catch return;
    _ = WriteFile(GetStdHandle(@bitCast(@as(i32, -12))), s.ptr, @intCast(s.len), null, null);
}

fn env(name: [*:0]const u8, buf: []u8, default: []const u8) []const u8 {
    const n = GetEnvironmentVariableA(name, buf.ptr, @intCast(buf.len));
    if (n == 0 or n >= buf.len) return default;
    return buf[0..n];
}

export fn R_init_poke(dll: ?*anyopaque) callconv(.c) void {
    _ = dll;
    // a fault ends the process with its exit code, no Windows Error
    // Reporting dialog (SEM_FAILCRITICALERRORS | SEM_NOGPFAULTERRORBOX)
    _ = SetErrorMode(0x0001 | 0x0002);
    var tb: [64:0]u8 = @splat(0);
    var qb: [16]u8 = undefined;
    const table = env("POKE_TABLE", &tb, "gotoblas_HASWELL");
    if (table.ptr != &tb) @memcpy(tb[0..table.len], table);
    tb[table.len] = 0;
    const q = std.fmt.parseInt(i32, env("POKE_Q", &qb, "512"), 10) catch 512;
    const h = GetModuleHandleA("openblas.dll") orelse return say("poke: openblas.dll is not loaded", .{});
    const t: [*]u8 = @ptrCast(GetProcAddress(h, @ptrCast(&tb)) orelse return say("poke: openblas.dll exports no {s}", .{table}));
    const cur: ?*const ?*anyopaque = @ptrCast(@alignCast(GetProcAddress(h, "gotoblas")));
    const active = if (cur) |c| c.* == @as(?*anyopaque, @ptrCast(t)) else false;
    const qp: *align(1) i32 = @ptrCast(t + dgemm_q_off);
    const pp: *align(1) i32 = @ptrCast(t + dgemm_q_off - 4);
    say("poke: {s} dgemm P {d}, Q {d} -> {d}; gotoblas points at it: {}", .{ table, pp.*, qp.*, q, active });
    qp.* = q;
}
```


## ob3.ps1 (F21)

One Rterm per case, in the installed openblas tree (0.3.33, the pin) and
in a copy with the 0.3.34 `_2` DLL, with and without the poke, then
Sandybridge's table and one thread.

```powershell
# b15-blas OB-3 (diagnostic, scratch only): force OpenBLAS 0.3.34's Zen 4/5
# dgemm blocking (Q 512) on kappa's Intel CPU with poke.dll, in the
# installed openblas tree (0.3.33, the pin) and in a copy with 0.3.34.
param([string]$Root = 'C:\Users\admin\rz-b15-blas')
$ErrorActionPreference = 'stop'
$d = Join-Path $Root 'ob3'
$tree = Join-Path $Root 'dist\slim-openblas\R-4.6.2-zig\Library\lib\R'
$poke = (Join-Path $d 'poke.dll') -replace '\\', '/'
$copy = Join-Path $d 'R034'
if (-not (Test-Path $copy)) {
  Copy-Item -Recurse $tree $copy
  Copy-Item -Force (Join-Path $d 'openblas-0.3.34.dll') (Join-Path $copy 'bin\x64\openblas.dll')
}
$pre = @(
  'options(matprod = "internal")',
  'x <- diff(log(EuStockMarkets)); y <- embed(x, 7L)',
  'X <- cbind(1, y[, 5:28]); Y <- t(y[, 1:4]); XX <- crossprod(X)',
  'options(matprod = "default")'
) -join "`n"
$calls = [ordered]@{
  'dsyrk k=128'           = 'invisible(crossprod(X[1:128, ]))'
  'dsyrk k=160'           = 'invisible(crossprod(X[1:160, ]))'
  'dsyrk crossprod(X) k=1853' = 'invisible(crossprod(X))'
  'dgemm Y %*% X k=1853'  = 'invisible(Y %*% X)'
  'ar.ols'                = 'invisible(ar.ols(x, order.max = 6, demean = FALSE, intercept = TRUE))'
}
$n = 0
$rows = New-Object System.Collections.Generic.List[object]
function Run-Case([string]$tag, [string]$rterm, [string]$label, [bool]$dopoke, [hashtable]$vars) {
  $script:n++
  $f = Join-Path $d ('case{0:D3}.R' -f $script:n)
  $body = $pre + "`n"
  if ($dopoke) { $body += "dyn.load('$poke')`n" }
  $body += $calls[$label] + "`ncat('ok\n')"
  Set-Content -Path $f -Encoding ascii -Value $body
  foreach ($k in $vars.Keys) { Set-Item "env:$k" $vars[$k] }
  $ErrorActionPreference = 'continue'
  $out = (& $rterm --no-echo --vanilla "--file=$f" 2>&1 | ForEach-Object { "$_" }) -join ' | '
  $rc = $LASTEXITCODE
  $ErrorActionPreference = 'stop'
  foreach ($k in $vars.Keys) { Remove-Item "env:$k" -ErrorAction SilentlyContinue }
  $r = [pscustomobject]@{ tree = $tag; poke = $dopoke; env = (($vars.Keys | ForEach-Object { "$_=$($vars[$_])" }) -join ' '); case = $label; exit = ('0x{0:X8}' -f $rc); output = $out }
  $rows.Add($r)
  "{0,-6} poke={1,-5} {2,-50} {3,-26} {4}  {5}" -f $r.tree, $r.poke, $r.env, $r.case, $r.exit, $r.output
}
foreach ($t in @(@('0.3.33', (Join-Path $tree 'bin\x64\Rterm.exe')), @('0.3.34', (Join-Path $copy 'bin\x64\Rterm.exe')))) {
  foreach ($p in $false, $true) {
    foreach ($c in $calls.Keys) { Run-Case $t[0] $t[1] $c $p @{} }
  }
  # Sandybridge's DGEMM kernel has no stack buffer (b14-openblas F4)
  foreach ($c in 'dsyrk k=160', 'dsyrk crossprod(X) k=1853', 'ar.ols') {
    Run-Case $t[0] $t[1] $c $true @{ OPENBLAS_CORETYPE = 'Sandybridge'; POKE_TABLE = 'gotoblas_SANDYBRIDGE' }
  }
  # one thread, Haswell poked
  Run-Case $t[0] $t[1] 'ar.ols' $true @{ OPENBLAS_NUM_THREADS = '1' }
}
"== summary"
$rows | Format-Table -AutoSize -Property tree, poke, env, case, exit | Out-String -Width 300
```


## ob8.sh (F22)

quadprog 1.5-8 and a two-function package calling `dgesv_` and `ddot_`
through `$(LAPACK_LIBS) $(BLAS_LIBS)`, each built in both compile trees
and loaded in both installed trees (8 cases).

```sh
#!/bin/sh
# b15-blas OB-8 (osx): packages built in one tree, loaded in the other.
# Run with `pixi run bash <this>` from the project root (zig on PATH).
set -u
P=$(pwd); W=$P/build/ob8; rm -rf "$W"; mkdir -p "$W/src/dgesvt/R" "$W/src/dgesvt/src"
cat > "$W/src/dgesvt/DESCRIPTION" <<'EOF'
Package: dgesvt
Version: 0.1
Title: Calls dgesv and ddot Through LAPACK_LIBS and BLAS_LIBS
Description: The b15-blas OB-8 cross-load test.
License: GPL-2
Authors@R: person("b15", "test", email = "b15@example.invalid", role = c("aut", "cre"))
NeedsCompilation: yes
EOF
printf 'useDynLib(dgesvt, .registration = TRUE)\nexport(solve2, dot2)\n' > "$W/src/dgesvt/NAMESPACE"
printf 'solve2 <- function(A, b) .Call(C_solve2, A, b)\ndot2 <- function(x, y) .Call(C_dot2, x, y)\n' > "$W/src/dgesvt/R/f.R"
printf 'PKG_LIBS = $(LAPACK_LIBS) $(BLAS_LIBS) $(FLIBS)\n' > "$W/src/dgesvt/src/Makevars"
cat > "$W/src/dgesvt/src/d.c" <<'EOF'
#include <R.h>
#include <Rinternals.h>
#include <R_ext/BLAS.h>
#include <R_ext/Lapack.h>
#include <R_ext/Rdynload.h>
static SEXP solve2(SEXP A, SEXP b) {
    int n = nrows(A), nrhs = 1, info = 0, *ipiv = (int *) R_alloc(n, sizeof(int));
    SEXP a = PROTECT(duplicate(A)), x = PROTECT(duplicate(b));
    F77_CALL(dgesv)(&n, &nrhs, REAL(a), &n, ipiv, REAL(x), &n, &info);
    UNPROTECT(2);
    return x;
}
static SEXP dot2(SEXP x, SEXP y) {
    int n = LENGTH(x), one = 1;
    return ScalarReal(F77_CALL(ddot)(&n, REAL(x), &one, REAL(y), &one));
}
static const R_CallMethodDef calls[] = {{"C_solve2", (DL_FUNC) &solve2, 2}, {"C_dot2", (DL_FUNC) &dot2, 2}, {NULL, NULL, 0}};
void R_init_dgesvt(DllInfo *dll) { R_registerRoutines(dll, NULL, calls, NULL, NULL); R_useDynamicSymbols(dll, FALSE); R_forceSymbols(dll, TRUE); }
EOF
CT=$P/build/compile-tree
"$CT/slim/R-4.6.2-zig/bin/Rscript" -e 'download.packages("quadprog", destdir = commandArgs(TRUE)[1], repos = "https://cloud.r-project.org", type = "source")' "$W/src" > "$W/download.log" 2>&1
q=$(ls "$W"/src/quadprog_*.tar.gz)
echo "quadprog: $q"
for t in slim slim-openblas; do
  mkdir -p "$W/lib-$t"
  "$CT/$t/R-4.6.2-zig/bin/R" CMD INSTALL -l "$W/lib-$t" "$W/src/dgesvt" "$q" > "$W/install-$t.log" 2>&1
  echo "install in $t: rc=$?"
  for so in "$W/lib-$t"/*/libs/*.so; do
    echo "  $(basename "$so"): $(otool -L "$so" | sed 1d | awk '{print $1}' | tr '\n' ' ')"
    nm -m "$so" | grep -E "_(dgesv|ddot|dpofa|dposl|dtrsl|dgemv|daxpy|dscal)_$" | sed 's/^/    /'
  done
done
for built in slim slim-openblas; do
  for run in slim slim-openblas; do
    out=$("$P/dist/$run/R-4.6.2-zig/bin/Rscript" -e '
      L <- commandArgs(TRUE)[1]
      library(dgesvt, lib.loc = L)
      stopifnot(isTRUE(all.equal(solve2(diag(2) * 2, c(2, 4)), c(1, 2))), dot2(c(1, 2, 3), c(1, 2, 3)) == 14)
      library(quadprog, lib.loc = L)
      r <- solve.QP(diag(2), c(1, 1), matrix(0, 2, 0), numeric())
      stopifnot(isTRUE(all.equal(r$solution, c(1, 1))))
      cat("ok\n")' "$W/lib-$built" 2>&1)
    echo "built in $built, run in $run: rc=$? $(echo "$out" | tr '\n' ' ' | cut -c1-300)"
  done
done
echo OB8-DONE
```
