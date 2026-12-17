# Rscript two-openmp-windows.R mkl-first|r-first: MKL's libiomp5md.dll, R's colSums() and data.table
# in one process; last line 'RESULT ok' and exit 0, or an error. D:/a/lib: a library with data.table;
# D:/a/mkl: a pixi project with conda-forge's mkl and intel-openmp.
a <- commandArgs(TRUE); .libPaths("D:/a/lib"); m <- "D:/a/mkl/.pixi/envs/default/Library/bin"
mkl <- function() { Sys.setenv(PATH = paste(normalizePath(m), Sys.getenv("PATH"), sep = ";")); dyn.load(file.path(m, "libiomp5md.dll")); dyn.load(file.path(m, "mkl_rt.2.dll"))
  n <- 1500L; set.seed(2); A <- matrix(runif(n * n), n) + diag(n) * n; b <- A %*% rep(1, n)
  function() { r <- .C("dgesv_", n, 1L, as.double(A), n, integer(n), x = as.double(b), n, info = 0L, PACKAGE = "mkl_rt.2"); r$info == 0 && max(abs(r$x - 1)) < 1e-8 } }
cs <- function() { m <- matrix(1, 2000, 2000); function() sum(colSums(m)) == 4e6 }
dt <- function() { library(data.table); setDTthreads(0L); set.seed(1); d <- data.table(g = sample.int(1e4, 3e6, TRUE), x = runif(3e6)); setDTthreads(1L); ref <- d[, sum(x), keyby = g]; setDTthreads(0L)
  function() isTRUE(all.equal(d[, sum(x), keyby = g], ref)) && getDTthreads() > 1L }
mk <- if (a[1] == "mkl-first") list(mkl, cs, dt) else list(cs, dt, mkl); fs <- list(); for (f in mk) { g <- f(); stopifnot(g()); fs <- c(fs, g) }
for (i in 1:20) for (f in fs) stopifnot(f()); cat("RESULT ok\n")
