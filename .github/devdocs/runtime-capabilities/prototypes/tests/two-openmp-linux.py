"""Two OpenMP runtimes in one Linux process. two-openmp-linux.py <runtime> <order>
runtime: torch | iomp-local | iomp-global | gomp-global ; order: py-first | r-first"""
import ctypes, faulthandler, glob, os, sys, re
faulthandler.enable(); rt, order = sys.argv[1:3]; stage = "start"
def st(s): print("STAGE", s, flush=True)
def other():
    st("other")
    if rt == "torch":
        import torch; a = torch.randn(2000, 2000)
        return lambda: abs(float(a.exp().sum())) > 0
    pat = "libiomp5.so" if rt.startswith("iomp") else "libgomp*.so*"
    sp = [p for p in sys.path if p.endswith("site-packages")][0]
    c = glob.glob(sys.prefix + "/lib/" + pat) + glob.glob(sp + "/torch.libs/" + pat) + glob.glob(sp + "/torch/lib/" + pat)
    mode = os.RTLD_GLOBAL if rt.endswith("global") else os.RTLD_LOCAL
    l = ctypes.CDLL(c[0], mode=mode)
    if rt.startswith("iomp"):
        m = ctypes.CDLL(glob.glob(sys.prefix + "/lib/libmkl_rt.so*")[0], mode=mode)
        n = 1500; A = (ctypes.c_double * (n * n))(*([1.0] * (n * n))); C = (ctypes.c_double * (n * n))()
        m.cblas_dgemm.argtypes = [ctypes.c_int] * 6 + [ctypes.c_double, ctypes.c_void_p, ctypes.c_int, ctypes.c_void_p, ctypes.c_int, ctypes.c_double, ctypes.c_void_p, ctypes.c_int]
        def f():
            m.cblas_dgemm(101, 111, 111, n, n, n, 1.0, A, n, A, n, 0.0, C, n); return C[0] == n and C[n * n - 1] == n
        return f
    return lambda: l.omp_get_max_threads() > 0
def r():
    st("r"); import rpy2.robjects as ro
    ro.r("library(data.table); setDTthreads(0L); set.seed(1); n <- 3e6; d <- data.table(g = sample.int(1e4, n, TRUE), x = runif(n)); d1 <- copy(d); f <- function() d[, .(s = sum(x)), keyby = g]$s; setDTthreads(1L); ref <- f(); setDTthreads(0L)")
    ro.r("stopifnot(sum(colSums(matrix(1, 1000, 1000))) == 1e6)")
    return lambda: ro.r("isTRUE(all.equal(f(), ref)) && getDTthreads() > 1L")[0]
fs = [other(), r()] if order == "py-first" else [r(), other()]
for i in range(30):
    for f in fs: assert f(), "wrong"
st("loops done")
ms = sorted({"/".join(x.split()[-1].split("/")[-3:]) for x in open("/proc/self/maps") if re.search(r"lib(g|i)?omp", x)})
print("RESULT ok", ms, flush=True)
