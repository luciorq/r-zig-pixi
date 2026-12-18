## r-zig-graphics' test (recipe.yaml; also r-zig-slim's, the
## compatibility name for the base and graphics): with the cairo module
## installed, capabilities() says so and every device draws, in the
## bundled fonts (runtime-capabilities RC-D4, RC-D9). Run with Rscript.
caps <- capabilities()
stopifnot(caps[["cairo"]], caps[["png"]], caps[["jpeg"]], caps[["tiff"]])
draw <- function(dev, ext, ...) {
  f <- tempfile(fileext = ext)
  get(dev)(f, ...)
  plot(1:10, main = "r-zig", family = "sans")
  text(5, 5, "serif", family = "serif"); text(5, 3, "mono", family = "mono")
  invisible(dev.off())
  if (!file.exists(f) || file.size(f) < 1000)
    stop(dev, "(", paste(names(list(...)), unlist(list(...)), sep = " = ", collapse = ", "), ") drew no file")
  f
}
magic <- function(f, n) readBin(f, "raw", n)
png_f <- draw("png", ".png", type = "cairo")
stopifnot(identical(magic(png_f, 4L), as.raw(c(0x89, 0x50, 0x4e, 0x47))))
jpeg_f <- draw("jpeg", ".jpeg", type = "cairo")
stopifnot(identical(magic(jpeg_f, 2L), as.raw(c(0xff, 0xd8))))
tiff_f <- draw("tiff", ".tiff", type = "cairo")
stopifnot(rawToChar(magic(tiff_f, 2L)) %in% c("II", "MM"))
invisible(draw("bmp", ".bmp", type = "cairo"))
svg_f <- draw("svg", ".svg")
stopifnot(any(grepl("<svg", readLines(svg_f, n = 5L, warn = FALSE), fixed = TRUE)))
pdf_f <- draw("cairo_pdf", ".pdf")
stopifnot(identical(rawToChar(magic(pdf_f, 4L)), "%PDF"))
invisible(draw("cairo_ps", ".ps"))
## the default png() of the OS (unix: cairo; Windows: its own device)
invisible(draw("png", ".png"))
## the fonts are the package's dependency: the bundled Liberation files
## in <prefix>/fonts/liberation, which R finds from R_HOME (patch 0021;
## R_HOME is <prefix>/lib/R, on Windows <prefix>/Library/lib/R)
fonts <- file.path(R.home(), if (.Platform$OS.type == "windows") "../../../fonts/liberation" else "../../fonts/liberation")
if (!length(list.files(fonts, pattern = "[.]ttf$"))) stop("no Liberation fonts in ", normalizePath(fonts, mustWork = FALSE))
## (on unix grSoftVersion()'s libpng, jpeg and libtiff are the X11
## module's answers, which r-zig does not build: empty there)
gs <- grSoftVersion()
cat("conda graphics OK: cairo ", gs[["cairo"]], ", pango ", gs[["pango"]],
    "; png, jpeg, tiff, bmp, svg, cairo_pdf and cairo_ps drawn\n", sep = "")
