# packages built from source into a new library; which libomp files this process has
lib <- tempfile("lib"); dir.create(lib); .libPaths(c(lib, .libPaths()))
options(repos = "https://cloud.r-project.org")
install.packages(c("data.table", "Rcpp", "RcppArmadillo", "jpeg", "png"), lib = lib, Ncpus = 6)
library(data.table, lib.loc = lib); setDTthreads(4)
d <- data.table(g = rep(1:1000, 1e4), x = 1); stopifnot(d[, sum(x), g][, all(V1 == 1e4)])
for (p in c("data.table", "Rcpp", "RcppArmadillo", "jpeg", "png")) { library(p, lib.loc = lib, character.only = TRUE); cat(p, "OK\n") }
if (file.exists("/proc/self/maps")) { m <- readLines("/proc/self/maps"); print(unique(sub(".* /", "/", m[grepl("omp[^/]*[.]so", m)]))) }
if (Sys.info()[["sysname"]] == "Darwin") print(unique(sub(".*(/[^ ]*libi?omp[^ ]*).*", "\\1", grep("libi?omp", system(paste("vmmap", Sys.getpid(), "2>/dev/null"), intern = TRUE), value = TRUE))))
cat("threads", getDTthreads(), "PK3-OK\n")
