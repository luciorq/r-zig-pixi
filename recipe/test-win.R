set.seed(1)
m <- matrix(rnorm(64), 8, 8)
stopifnot(max(abs(solve(m) %*% m - diag(8))) < 1e-9)
stopifnot(abs(det(qr.R(qr(m)))) > 0)
stopifnot(max(Mod(fft(fft(1:8), inverse = TRUE) / 8 - 1:8)) < 1e-9)
stopifnot(
  grepl("[0-9]+", "R 4", perl = TRUE),
  identical(memDecompress(memCompress("x")), charToRaw("x"))
)
## r-zig-base's Windows checks, beside test-base.R (recipe.yaml).
## OpenMP parallel regions in R itself (R.dll has OpenMP, as on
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
## The base's capabilities are test-base.R's. On Windows png, jpeg and
## tiff are TRUE from config.h (platform.c): the devices are
## grDevices.dll's, the base's (RC-D9), and are checked below by what
## they draw.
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
## the Windows bitmap devices (winbitmap.c, in grDevices.dll with
## zig-libpng, zig-libjpeg and zig-libtiff): png, jpeg, tiff and bmp each
## draw a file, without the graphics add-on (the cairo devices are its:
## test-graphics.R)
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
for (fmt in c("png", "jpeg", "tiff", "bmp")) {
  r <- draw(get(fmt), paste0(".", fmt))
  if (!r$made) stop(fmt, "(type = 'windows') wrote no file: ", paste(r$msgs, collapse = "; "))
}
cat("conda Windows bitmap devices OK: png, jpeg, tiff, bmp\n")
## sessionInfo() names the DLL that serves the BLAS, R's own Rblas-ref.dll
## with no R_ZIG_BLAS (Rblas.dll is a dispatcher, b16 T7), and Rlapack.dll,
## as unix names libRblas-ref and libRlapack (zigbuild/patches 0019;
## b15-blas OB-9)
si <- sessionInfo()
cat("BLAS:", si$BLAS, "\nLAPACK:", si$LAPACK, "\n")
stopifnot(tolower(basename(si$BLAS)) == "rblas-ref.dll",
          tolower(basename(si$LAPACK)) == "rlapack.dll")
cat("conda R OK (Windows)\n")
