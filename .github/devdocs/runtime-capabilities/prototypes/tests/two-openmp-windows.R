# Rscript two-openmp-windows.R <mkl|omq> <other-first|r-first>
# A second OpenMP runtime, R's own colSums() (R.dll) and data.table in one R process; each runs
# parallel work in turn. Last line 'RESULT ok' and exit 0, or an error (OMP: Error #15 is an abort).
#   mkl: MKL's libiomp5md.dll, through mkl_rt (x64 only).
#   omq: another build of libomp.dll under the name libomq.dll, through par.dll (any CPU).
# RZ_T (default D:/a) holds lib/ (data.table), mkl/ (the directory of the MKL DLLs' env) and
# omq/ (par.dll, libomq.dll); two-openmp-windows.sh makes them.
a <- commandArgs(TRUE); top <- Sys.getenv("RZ_T", "D:/a"); .libPaths(file.path(top, "lib"))
path <- function(d) Sys.setenv(PATH = paste(normalizePath(d), Sys.getenv("PATH"), sep = ";"))
mkl <- function() { m <- file.path(top, "mkl/.pixi/envs/default/Library/bin"); path(m)
  dyn.load(file.path(m, "libiomp5md.dll")); dyn.load(file.path(m, "mkl_rt.2.dll"))
  n <- 1500L; set.seed(2); A <- matrix(runif(n * n), n) + diag(n) * n; b <- A %*% rep(1, n)
  function() { r <- .C("dgesv_", n, 1L, as.double(A), n, integer(n), x = as.double(b), n, info = 0L, PACKAGE = "mkl_rt.2")
    r$info == 0 && max(abs(r$x - 1)) < 1e-8 } }
omq <- function() { d <- file.path(top, "omq"); path(d); dyn.load(file.path(d, "par.dll"))
  x <- as.double(1:4e6); want <- sum(x)
  function() { r <- .C("par_sum", x, length(x), s = 0, nt = 0L, PACKAGE = "par"); isTRUE(all.equal(r$s, want)) && r$nt > 1L } }
cs <- function() { m <- matrix(1, 2000, 2000); function() sum(colSums(m)) == 4e6 }
dt <- function() { library(data.table); setDTthreads(0L); set.seed(1); d <- data.table(g = sample.int(1e4, 3e6, TRUE), x = runif(3e6))
  setDTthreads(1L); ref <- d[, sum(x), keyby = g]; setDTthreads(0L)
  function() isTRUE(all.equal(d[, sum(x), keyby = g], ref)) && getDTthreads() > 1L }
other <- switch(a[1], mkl = mkl, omq = omq, stop("mkl or omq"))
mk <- if (a[2] == "other-first") list(other, cs, dt) else list(cs, dt, other)
fs <- list(); for (f in mk) { g <- f(); stopifnot(isTRUE(g())); fs <- c(fs, g) }
for (i in 1:20) for (f in fs) stopifnot(isTRUE(f()))
# the OpenMP runtimes this process has, by file: R's must be one file, the tested one
ps <- sprintf("(Get-Process -Id %d).Modules | Where-Object { $_.ModuleName -match 'omp|omq' } | ForEach-Object { $_.FileName }", Sys.getpid())
p <- sort(gsub("\\\\", "/", system2("powershell", c("-NoProfile", "-Command", shQuote(ps)), stdout = TRUE)))
cat("RUNTIMES", p, "\n"); m <- tolower(basename(p))
stopifnot(sum(m == "libomp.dll") == 1L, if (a[1] == "mkl") "libiomp5md.dll" %in% m else "libomq.dll" %in% m)
cat("RESULT ok\n")
