"""One process: R (rpy2, r-zig wheel) with torch / scikit-learn; steps run in the order given.
usage: two-openmp-macos.py step...   ->  last line 'RESULT ok' or a crash"""
import faulthandler, os, sys
faulthandler.enable()
G = {}
def np_():
    import numpy; return numpy
def torch_imp(): import torch; G["torch"] = torch
def sk_imp(): import sklearn; G["sk"] = sklearn
def r_imp(): import rpy2.robjects as ro; G["ro"] = ro
def torch():
    t, np = G["torch"], np_()
    t.manual_seed(0); a = t.randn(2000, 2000, dtype=t.float32)
    b = a.exp().sum(dim=1); c = a @ a  # exp/sum: libomp parallel regions; @: Accelerate
    ref = np.exp(a.numpy().astype("f8")).sum(axis=1)
    assert np.allclose(b.numpy(), ref, rtol=1e-3), "torch wrong"
    if os.environ.get("OMP_NUM_THREADS") != "1": assert t.get_num_threads() > 1, "torch one thread"
def sk():
    np = np_()
    from sklearn.cluster import KMeans
    r = np.random.default_rng(0); X = r.normal(size=(200000, 10)); X[:100000] += 3
    n = sorted(np.bincount(KMeans(n_clusters=2, n_init=2, random_state=0).fit(X).labels_).tolist())
    assert n == [100000, 100000], n
def r_cs():
    v = G["ro"].r("set.seed(1); m <- matrix(runif(4e6), 2000); c(isTRUE(all.equal(sum(colSums(m)), sum(m))), isTRUE(all.equal(sum(rowSums(m)), sum(m))), length(dist(m[1:200, ])) == 19900)")
    assert len(v) == 3 and all(x is True for x in v), "colSums wrong"
def dt():
    v = G["ro"].r('''suppressPackageStartupMessages(library(data.table)); setDTthreads(0L); set.seed(1); n <- 5e6
      d <- data.table(g = sample.int(1e4, n, TRUE), x = runif(n)); s <- d[, .(s = sum(x)), keyby = g]
      o <- data.table:::forderv(d, "x"); c(getDTthreads(), isTRUE(all.equal(s$s, as.numeric(rowsum(d$x, d$g)[, 1]))), !is.unsorted(d$x[o]))''')
    assert v[1] and v[2], "data.table wrong"
    if os.environ.get("OMP_NUM_THREADS") != "1": assert v[0] > 1, "data.table one thread"
for s in sys.argv[1:]:
    print("[step]", s, flush=True); globals()[s]()
print("RESULT ok", flush=True)
