set.seed(1)
m <- matrix(rnorm(64), 8, 8)
stopifnot(max(abs(solve(m) %*% m - diag(8))) < 1e-9)
stopifnot(abs(det(qr.R(qr(m)))) > 0)
stopifnot(max(Mod(fft(fft(1:8), inverse = TRUE) / 8 - 1:8)) < 1e-9)
stopifnot(
  grepl("[0-9]+", "R 4", perl = TRUE),
  identical(memDecompress(memCompress("x")), charToRaw("x"))
)
## OpenMP parallel regions in R itself (r-zig-slim has OpenMP, as on
## unix): colSums() (array.c, a region with 10 firstprivate values,
## entered even with 1 thread) and dist() (stats distance.c, a region
## only with more than 1 thread). Win-arm64 libomp builds have broken
## regions with more than six shared values (feat-win-arm64).
old <- .Internal(setMaxNumMathThreads(4L))
for (nt in c(1L, 4L)) {
  invisible(.Internal(setNumMathThreads(nt)))
  x <- matrix(as.double(1:600), 20)
  stopifnot(
    identical(colSums(x), vapply(1:30, function(j) sum(x[, j]), 0)),
    identical(colMeans(x), colSums(x) / 20)
  )
  d <- as.vector(dist(cbind(0:39 * 3, 0:39 * 4)))
  stopifnot(isTRUE(all.equal(d, unlist(lapply(1:39, function(j) 5 * seq_len(40 - j))))))
}
invisible(.Internal(setNumMathThreads(1L)))
invisible(.Internal(setMaxNumMathThreads(old)))
## r-zig-slim's profile, as on unix (the recipe's unix one-liner): the
## variant table is the same on every OS since 2026-11-14. On Windows
## capabilities() reads config.h only (platform.c), so the devices and
## tcltk are also checked by what they do.
## tcltk (build 13; win-arm64 since build 15): libR has HAVE_TCLTK and
## the tcltk package is the add-on r-zig-tcltk's.
caps <- capabilities()
stopifnot(
  caps[["cairo"]], caps[["png"]], caps[["ICU"]], caps[["iconv"]],
  caps[["libcurl"]],
  caps[["tcltk"]], !caps[["jpeg"]], !caps[["tiff"]], !caps[["NLS"]]
)
## iconvlist(): Riconv.dll's own list, GNU libiconv 1.18 with the extra
## encodings (zig-libiconv; one R on Windows, WIN-1 b), as unix's; no
## utils/iconvlist file on any OS (build.zig's installStaticTree)
stopifnot(length(iconvlist()) >= 600L, c("CP1252", "UTF-16LE") %in% iconvlist(),
          !nzchar(system.file("iconvlist", package = "utils")))
## "utf8", "CP65001" (patch 0026) and R's native encoding ("", CP65001 in
## R's UTF-8 locale). CP65001's result compared as bytes: R marks a
## result UTF-8 only for the names it knows ("utf8"), and outside a UTF-8
## locale (rattler-build's test sets LANG=C.UTF-8, which Windows' C
## runtime refuses, so R runs in "C") an unmarked string is not the
## UTF-8 literal; "" is ASCII in "C", so it is checked in a UTF-8 locale only
stopifnot(identical(iconv("caf\u00e9", "UTF-8", "utf8"), "caf\u00e9"),
          identical(iconv("caf\u00e9", "UTF-8", "CP65001", toRaw = TRUE)[[1L]], charToRaw(enc2utf8("caf\u00e9"))),
          !l10n_info()[["UTF-8"]] || !is.na(iconv("caf\u00e9", "UTF-8", "")))
## the cairo devices draw: winCairo.dll loads on first use, and
## capabilities("cairo") is TRUE even when it cannot load
f <- tempfile(fileext = ".svg"); svg(f); plot(1:10); invisible(dev.off())
stopifnot(file.size(f) > 1000)
## the Windows bitmap devices (winbitmap.c): png draws a file; jpeg and
## tiff fail cleanly (the r-zig stubs, zigbuild/patches 0015) with R's
## warning or error and no file
draw <- function(dev, ext) {
  f <- tempfile(fileext = ext)
  msgs <- character()
  res <- tryCatch(withCallingHandlers({
    dev(f, type = "windows"); plot(1:10); invisible(dev.off()); "drawn"
  }, warning = function(w) {
    msgs <<- c(msgs, conditionMessage(w)); invokeRestart("muffleWarning")
  }), error = function(e) paste("error:", conditionMessage(e)))
  graphics.off()
  list(made = file.exists(f) && file.size(f) > 100, msgs = c(res, msgs))
}
r <- draw(png, ".png")
if (!r$made) stop("png(type = 'windows') wrote no file: ", paste(r$msgs, collapse = "; "))
for (fmt in c("jpeg", "tiff")) {
  r <- draw(get(fmt), paste0(".", fmt))
  if (r$made) stop(fmt, "() wrote a file, but r-zig-slim has no ", fmt)
  # "drawn" alone: the device opened and closed without a word (an error
  # replaces "drawn"; a warning follows it), as in scripts/smoke-test.sh
  if (identical(r$msgs, "drawn")) stop(fmt, "() wrote no file and gave no warning or error")
  cat(fmt, "() fails cleanly: ", paste(r$msgs, collapse = "; "), "\n", sep = "")
}
## sessionInfo() names the DLL that serves the BLAS, R's own Rblas-ref.dll
## with no R_ZIG_BLAS (Rblas.dll is a dispatcher, b16 T7), and Rlapack.dll,
## as unix names libRblas-ref and libRlapack (zigbuild/patches 0019;
## b15-blas OB-9)
si <- sessionInfo()
cat("BLAS:", si$BLAS, "\nLAPACK:", si$LAPACK, "\n")
stopifnot(tolower(basename(si$BLAS)) == "rblas-ref.dll",
          tolower(basename(si$LAPACK)) == "rlapack.dll")
cat("conda R OK\n")
## tcltk: the package is r-zig-tcltk's, so r-zig-slim has none
if (nzchar(system.file(package = "tcltk"))) stop("r-zig-slim has a tcltk package; it is r-zig-tcltk's")
cat("conda tcltk: none in the base (r-zig-tcltk's)\n")
