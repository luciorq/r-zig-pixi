## r-zig-base's test (recipe.yaml), every OS: the base alone, in an env
## that has none of the add-ons (r-zig-graphics, r-zig-translations,
## r-zig-tcltk). Numerics, compression, and what capabilities() says of
## an R whose optional parts are not installed (patch 0028;
## runtime-capabilities RC-D4, RC-D9, RC-D11). Run with Rscript.
set.seed(1)
m <- matrix(rnorm(64), 8, 8)
stopifnot(max(abs(solve(m) %*% m - diag(8))) < 1e-9)
stopifnot(abs(det(qr.R(qr(m)))) > 0)
stopifnot(max(Mod(fft(fft(1:8), inverse = TRUE) / 8 - 1:8)) < 1e-9)
stopifnot(
  grepl("[0-9]+", "R 4", perl = TRUE),
  identical(memDecompress(memCompress("x")), charToRaw("x"))
)
win <- .Platform$OS.type == "windows"
caps <- capabilities()
## always in the base: ICU, iconv, libcurl and the translation code
stopifnot(caps[["ICU"]], caps[["iconv"]], caps[["libcurl"]], caps[["NLS"]],
          !caps[["X11"]], !caps[["aqua"]])
## the add-ons are not installed, and capabilities() says so
stopifnot(!caps[["cairo"]], !caps[["tcltk"]],
          !nzchar(system.file(package = "tcltk")),
          !nzchar(system.file(package = "translations")))
## the bitmap devices: the cairo module's on unix, grDevices.dll's on
## Windows (test-win.R draws with them there)
bitmap <- c(caps[["png"]], caps[["jpeg"]], caps[["tiff"]])
if (!identical(bitmap, rep(win, 3L)))
  stop("capabilities() png, jpeg, tiff: ", paste(bitmap, collapse = " "),
       "; the base has ", if (win) "all three (grDevices.dll)" else "none (they are r-zig-graphics')")
## readline is in libR on unix (zig-readline; RC-D7)
if (!win && !nzchar(extSoftVersion()[["readline"]])) stop("libR has no readline")
stopifnot(length(iconvlist()) > 100L, !nzchar(system.file("iconvlist", package = "utils")))
## pdf() and postscript() are grDevices' own and draw
for (dev in c("pdf", "postscript")) {
  f <- tempfile(fileext = paste0(".", dev))
  get(dev)(f); plot(1:10); invisible(dev.off())
  if (!file.exists(f) || file.size(f) < 1000) stop(dev, "() drew no file")
}
## a cairo device stops and names the package that has the module; no
## device opens (it was a warning and a plot in Rplots.pdf)
tried <- if (win) c("svg", "cairo_pdf") else c("png", "jpeg", "tiff", "bmp", "svg", "cairo_pdf", "cairo_ps")
for (dev in tried) {
  msg <- tryCatch({ get(dev)(tempfile()); "a device opened" }, error = conditionMessage)
  if (!is.null(dev.list())) { graphics.off(); stop(dev, "() opened a device without the cairo module") }
  if (!grepl("r-zig-graphics", msg, fixed = TRUE))
    stop(dev, "() without the cairo module: '", msg, "', which does not name r-zig-graphics")
}
if (win) {
  msg <- tryCatch({ png(tempfile(), type = "cairo"); "a device opened" }, error = conditionMessage)
  graphics.off()
  if (!grepl("r-zig-graphics", msg, fixed = TRUE))
    stop("png(type = \"cairo\") without winCairo.dll: '", msg, "', which does not name r-zig-graphics")
}
## R's reference BLAS serves without r-zig-openblas, whatever R_ZIG_BLAS
## asks for but a file (the add-on's library is not beside libRblas)
if (!Sys.getenv("R_ZIG_BLAS") %in% c("", "r", "R")) {
  cat("the BLAS not checked: R_ZIG_BLAS is set (", Sys.getenv("R_ZIG_BLAS"), ")\n", sep = "")
} else {
  stopifnot(identical(sum(crossprod(matrix(as.numeric(1:6), 2))), 225))
  blas <- extSoftVersion()[["BLAS"]]
  if (grepl("openblas", blas, ignore.case = TRUE)) stop("the base alone has ", blas, " as its BLAS")
}
## R speaks English without the catalogs, whatever the language asked for
Sys.setenv(LANGUAGE = "de")
msg <- tryCatch(log(-1), warning = conditionMessage)
if (!identical(msg, "NaNs produced")) stop("log(-1) with LANGUAGE=de and no translations package: '", msg, "'")
cat("conda R OK: the base alone (cairo ", caps[["cairo"]], ", png ", caps[["png"]],
    ", tcltk ", caps[["tcltk"]], ", NLS ", caps[["NLS"]], ")\n", sep = "")
