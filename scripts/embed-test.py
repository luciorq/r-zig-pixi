"""R embedded in another program that loads libR RTLD_LOCAL (b16 review1
finding 1): Python's ctypes, as rpy2's ABI mode does. The BLAS dispatcher
loads libRblas-ref RTLD_LOCAL too, so libRblas-ref must find xerbla_ in
libR by its own dependency, not in the global scope (build.zig links it
to libR). Calls BLAS through R (crossprod, %*%) and LAPACK (solve), and
prints what serves BLAS.

  python3 -I scripts/embed-test.py <R_HOME>

unix only (Windows' Rblas-ref.dll imports R.dll by name). Exit 0 when the
numbers are right; a process that dies or prints a wrong number fails.
"""
import ctypes
import os
import sys

if len(sys.argv) != 2:
    sys.exit("usage: embed-test.py <R_HOME>")
rhome = sys.argv[1]
os.environ["R_HOME"] = rhome
ext = ".dylib" if sys.platform == "darwin" else ".so"
# ctypes' default mode is RTLD_GLOBAL on macOS: RTLD_LOCAL by name
lib = ctypes.CDLL(os.path.join(rhome, "lib", "libR" + ext), mode=os.RTLD_LOCAL)
if hasattr(ctypes.CDLL(None), "Rf_initialize_R"):
    sys.exit("error: libR is in the global scope; the test needs it local")

argv = [b"R", b"--vanilla", b"--silent", b"--no-echo"]
lib.Rf_initialize_R(len(argv), (ctypes.c_char_p * len(argv))(*argv))
# Python's stack is not R's main thread's: no C stack check
ctypes.c_size_t.in_dll(lib, "R_CStackLimit").value = ctypes.c_size_t(-1).value
lib.setup_Rmainloop()

lib.R_ParseEvalString.restype = ctypes.c_void_p
lib.R_ParseEvalString.argtypes = [ctypes.c_char_p, ctypes.c_void_p]
lib.Rf_asReal.restype = ctypes.c_double
lib.Rf_asReal.argtypes = [ctypes.c_void_p]
glob = ctypes.c_void_p.in_dll(lib, "R_GlobalEnv")


def ev(code):
    return lib.Rf_asReal(lib.R_ParseEvalString(code.encode(), glob))


checks = [
    # dsyrk_ (BLAS): t(m) %*% m of matrix(1:6, 2)
    ("sum(crossprod(matrix(as.double(1:6), 2)))", 225.0),
    # dgemm_ (BLAS)
    ("sum(matrix(as.double(1:6), 2) %*% matrix(as.double(1:6), 3))", 163.0),
    # dgesv_ (LAPACK, Rlapack, which calls BLAS through the dispatcher)
    ("sum(solve(matrix(c(2, 1, 1, 3), 2), c(1, 2)))", 0.8),
]
bad = 0
for code, want in checks:
    got = ev(code)
    ok = abs(got - want) < 1e-12
    bad += not ok
    print(f"{'ok ' if ok else 'BAD'} {code} = {got!r} (want {want!r})")
lib.R_ParseEvalString(b'cat("BLAS:", extSoftVersion()[["BLAS"]], "\\n")', glob)
sys.stdout.flush()
lib.Rf_endEmbeddedR(0)
if bad:
    sys.exit(f"error: {bad} wrong result(s) with libR loaded RTLD_LOCAL")
print("embedded R with libR loaded RTLD_LOCAL: BLAS and LAPACK work")
