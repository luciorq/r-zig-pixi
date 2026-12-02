# cxxmix (row smoke `@cxxmix.R`, b15-stress ST7): C++ (and Rust, Go)
# packages of the run in one R process, as a user's session has them. Each
# row loads its package in a fresh R; here they share one. On macOS and
# Windows each package's DLL carries zig's static libc++, next to
# conda-forge's shared libc++ (macOS) and prebuilt libc++ code (V8, the
# r-windows bundles); on linux all C++ is libstdc++ (CXX-STDLIB.md
# decision 2). Those of the fixed list `pkgs` that the run installed are
# loaded (the others are listed; a C++ package of the run that is not in
# the list is not loaded here); then one error path per package that has
# one, each a C++ (or Rust) exception turned into an R error inside its
# own library, and two
# working calls (ragg's text through textshaping's C++ API, duckdb): an R
# error or a value, never a crash ('terminate called', 'irrecoverable
# exception'). Last, the C++ runtimes in the process: linux, at most one
# libstdc++ and no libc++; Windows, no libc++.dll, libstdc++-6.dll,
# libgcc_s_seh-1.dll or libunwind.dll; macOS, the libc++ dylibs, printed.
pkgs <- c("Rcpp", "RcppArmadillo", "RcppParallel", "sf", "terra", "gdalraster", "s2", "lwgeom", "arrow", "V8",
          "protolite", "RProtoBuf", "duckdb", "stringi", "magick", "textshaping", "ragg", "qs2", "igraph", "lme4",
          "mlpack", "rstan", "tok", "gifski", "cgo")
have <- pkgs[nzchar(vapply(pkgs, function(p) system.file(package = p), ""))]
loaded <- have[vapply(have, function(p) isTRUE(tryCatch(requireNamespace(p, quietly = TRUE), error = function(e) FALSE)), NA)]
cat("installed:", have, "\nloaded:", loaded, "\nnot loaded:", setdiff(have, loaded), "\nnot installed:", setdiff(pkgs, have), "\n")
nofile <- function(ext) file.path(tempdir(), paste0("cxxmix-none", ext))
bad_png <- tempfile(fileext = ".png")
writeLines("not a png", bad_png)
paths <- list(
  magick = function() magick::image_read(nofile(".png")),
  sf = function() sf::st_read(nofile(".shp"), quiet = TRUE),
  terra = function() terra::rast(nofile(".tif")),
  V8 = function() V8::v8()$eval("throw new Error('x')"),
  protolite = function() protolite::unserialize_pb(as.raw(c(10, 255))),
  arrow = function() arrow::read_parquet(nofile(".parquet")),
  duckdb = function() {
    con <- DBI::dbConnect(duckdb::duckdb())
    on.exit(DBI::dbDisconnect(con, shutdown = TRUE))
    DBI::dbGetQuery(con, "SELEC 1")
  },
  RcppArmadillo = function() RcppArmadillo::fastLm(matrix(1, 2, 3), 1:5),
  stringi = function() stringi::stri_trans_general("x", "Bogus-Id"),
  tok = function() tok::tokenizer$from_file(nofile(".json")),
  gifski = function() gifski::gifski(bad_png, tempfile(fileext = ".gif"), width = 2, height = 2, progress = FALSE))
got <- vapply(intersect(names(paths), loaded), function(p) {
  tryCatch({ paths[[p]](); "value" }, error = function(e) paste("R error:", substr(conditionMessage(e), 1, 100)))
}, "")
print(got)
work <- logical()
if (all(c("ragg", "textshaping") %in% loaded)) {
  f <- tempfile(fileext = ".png")
  ragg::agg_png(f)
  plot(1)
  text(1, 1, "abc")
  invisible(dev.off())
  work[["ragg"]] <- file.exists(f)
}
if ("duckdb" %in% loaded) {
  con <- DBI::dbConnect(duckdb::duckdb())
  work[["duckdb"]] <- DBI::dbGetQuery(con, "select 42 as x")$x == 42
  DBI::dbDisconnect(con, shutdown = TRUE)
}
runtimes <- TRUE
switch(Sys.info()[["sysname"]],
  Linux = {
    maps <- unique(sub("^.* ", "", readLines("/proc/self/maps")))
    stdcxx <- grep("/libstdc\\+\\+\\.so", maps, value = TRUE)
    libcxx <- grep("/libc\\+\\+(abi)?\\.so", maps, value = TRUE)
    cat("libstdc++:", stdcxx, "\nlibc++:", libcxx, "\n")
    runtimes <- length(stdcxx) <= 1 && !length(libcxx)
  },
  Windows = {
    m <- system2("tasklist", c("/m", "/fo", "csv", "/nh", "/fi", paste0('"PID eq ', Sys.getpid(), '"')), stdout = TRUE)
    mods <- tolower(trimws(unlist(strsplit(gsub('"', "", paste(m, collapse = ",")), ","))))
    cxx <- intersect(mods, c("libc++.dll", "libstdc++-6.dll", "libgcc_s_seh-1.dll", "libunwind.dll"))
    cat("modules:", length(mods), "; C++ runtime DLLs:", cxx, "\n")
    runtimes <- length(mods) > 3 && !length(cxx)
  },
  Darwin = {
    # by path: lsof is in /usr/sbin, which stress.R's narrowed PATH leaves out
    lsof <- if (file.exists("/usr/sbin/lsof")) "/usr/sbin/lsof" else "lsof"
    l <- tryCatch(suppressWarnings(system2(lsof, c("-p", Sys.getpid(), "-Fn"), stdout = TRUE)), error = function(e) character())
    cat("libc++ dylibs:", unique(grep("libc\\+\\+", sub("^n", "", l), value = TRUE)), "\n")
  })
invisible(gc())
print(c(work, runtimes = runtimes))
all(work) && runtimes
