## r-zig-openblas' test (recipe.yaml): with the add-on's file beside
## libRblas (Rblas.dll), R's BLAS is OpenBLAS without any variable; with
## R_ZIG_BLAS=r it is R's reference BLAS again (runtime-capabilities
## RC-D12, RC-I18). The provider is chosen at the first BLAS call of a
## process, so each case is a child R. Run with Rscript.
lib <- if (.Platform$OS.type == "windows") R.home("bin") else file.path(R.home(), "lib")
f <- switch(Sys.info()[["sysname"]], Windows = "libopenblas_zig.dll", Darwin = "libopenblas_zig.0.dylib", "libopenblas_zig.so.0")
if (!file.exists(file.path(lib, f))) stop("no ", f, " in ", lib)
ask <- function(value) {
  rs <- file.path(R.home("bin"), "Rscript")
  code <- shQuote(paste(
    "x <- matrix(as.numeric(1:6), 2); y <- crossprod(x);",
    "z <- matrix(complex(real = 1:4, imaginary = 4:1), 2); w <- Conj(t(z)) %*% z;",
    "cat(extSoftVersion()[['BLAS']], sum(y), Re(sum(w)), Im(sum(w)), sep = '\\n')"))
  old <- Sys.getenv("R_ZIG_BLAS", unset = NA)
  on.exit(if (is.na(old)) Sys.unsetenv("R_ZIG_BLAS") else Sys.setenv(R_ZIG_BLAS = old))
  if (is.na(value)) Sys.unsetenv("R_ZIG_BLAS") else Sys.setenv(R_ZIG_BLAS = value)
  out <- system2(rs, c("--vanilla", "-e", code), stdout = TRUE)
  if (length(out) != 4L) stop("the child R gave: ", paste(out, collapse = " | "))
  out
}
want <- c("225", "104", "0")
for (v in list(NA, "openblas", "r")) {
  got <- ask(v)
  what <- if (is.na(v)) "R_ZIG_BLAS not set" else paste0("R_ZIG_BLAS=", v)
  ref <- identical(v, "r")
  if (grepl("libopenblas_zig", got[1L], fixed = TRUE) == ref)
    stop(what, ": the BLAS is ", got[1L], ", expected ", if (ref) "R's reference BLAS" else f)
  if (!identical(got[-1L], want)) stop(what, ": crossprod and the complex product gave ", paste(got[-1L], collapse = " "))
  cat(what, ":", got[1L], "\n")
}
cat("conda openblas OK\n")
