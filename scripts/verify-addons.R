## verify-addons.sh's step 4 (runtime-capabilities RC-D6, RC-F23): one R
## session that starts on the base alone and gets each add-on's files
## while it runs, as `pixi add r-zig-graphics` in another terminal would
## bring them. capabilities() answers from the files (patch 0028), so it
## follows them without a restart of R.
##   Rscript verify-addons.R <built tree> <copy> <lists dir> <add-on>...
## <copy> holds the base's files; <lists dir>/<add-on> the add-on's
## files, relative to a tree. Run with the copy's Rscript.
args <- commandArgs(trailingOnly = TRUE)
tree <- args[1]; copy <- args[2]; lists <- args[3]; addons <- args[-(1:3)]
stopifnot(length(addons) > 0, dir.exists(tree), dir.exists(copy))
if (!identical(normalizePath(R.home()), normalizePath(file.path(copy, if (.Platform$OS.type == "windows") "Library/lib/R" else "lib/R"))))
  stop("this R (", R.home(), ") is not the copy's (", copy, ")")
win <- .Platform$OS.type == "windows"
files <- function(a) readLines(file.path(lists, a))
put <- function(a) {
  f <- files(a)
  for (d in unique(dirname(f))) dir.create(file.path(copy, d), recursive = TRUE, showWarnings = FALSE)
  ## links (libtcl8.6.so and the like) are copied as what they point to
  ok <- file.copy(file.path(tree, f), file.path(copy, f), overwrite = TRUE, copy.mode = TRUE)
  if (!all(ok)) stop("could not copy ", sum(!ok), " files of ", a, ", first ", f[!ok][1])
}
take <- function(a) invisible(file.remove(file.path(copy, files(a))))
caps <- function() capabilities(c("cairo", "png", "jpeg", "tiff", "tcltk"))
expect <- function(what, graphics, tcltk) {
  want <- c(cairo = graphics, png = graphics || win, jpeg = graphics || win, tiff = graphics || win, tcltk = tcltk)
  got <- caps()
  if (!identical(got[names(want)], want))
    stop(what, ": capabilities() says ", paste(names(got), got, collapse = ", "),
         "; expected ", paste(names(want), want, collapse = ", "))
  cat(sprintf("%-46s %s\n", what, paste(names(got), got, collapse = ", ")))
}
cairo_error <- function() {
  msg <- tryCatch({ svg(tempfile()); "a device opened" }, error = conditionMessage)
  graphics.off()
  if (!grepl("r-zig-graphics", msg, fixed = TRUE)) stop("svg() without the cairo module: '", msg, "'")
}

expect("the base alone", FALSE, FALSE)
cairo_error()
if ("graphics" %in% addons) {
  put("graphics")
  expect("graphics arrived (nothing drawn yet)", TRUE, FALSE)
  ## taken away before the module is loaded (Windows cannot remove a
  ## loaded DLL): FALSE again, and the error again
  take("graphics")
  expect("graphics taken away", FALSE, FALSE)
  cairo_error()
  put("graphics")
  expect("graphics arrived again", TRUE, FALSE)
  for (dev in c("png", "jpeg", "tiff", "svg", "cairo_pdf")) {
    f <- tempfile()
    if (dev %in% c("png", "jpeg", "tiff")) get(dev)(f, type = "cairo") else get(dev)(f)
    plot(1:10, main = dev); invisible(dev.off())
    if (!file.exists(f) || file.size(f) < 1000) stop(dev, "() drew no file in the session that got the module")
  }
  cat("png(), jpeg(), tiff(), svg() and cairo_pdf() draw in the same session\n")
}
g <- "graphics" %in% addons
if ("tcltk" %in% addons) {
  if (nzchar(system.file(package = "tcltk"))) stop("the base has a tcltk package")
  put("tcltk")
  expect("tcltk arrived", g, TRUE)
  suppressWarnings(library(tcltk))
  stopifnot(identical(tclvalue(.Tcl("expr {6*7}")), "42"))
  cat("library(tcltk) loads and runs Tcl ", tclvalue(.Tcl("info patchlevel")), " in the same session\n", sep = "")
}
if ("translations" %in% addons) {
  if (nzchar(system.file(package = "translations"))) stop("the base has a translations package")
  put("translations")
  if (!nzchar(system.file(package = "translations"))) stop("the translations package did not arrive")
  expect("translations arrived", g, "tcltk" %in% addons)
  ## the catalogs are read when a session starts (RC-F14): this one keeps
  ## its language, the next one has them (test-translations.R)
  cat("translations are there for the next session\n")
}
if ("openblas" %in% addons) {
  ## The BLAS is chosen at the first BLAS call of a process (the
  ## dispatcher, zigbuild/rblas/dispatch.zig): a session that has made
  ## one keeps its BLAS when the add-on's file arrives, and the next
  ## session takes the file (test-openblas.R)
  x <- crossprod(matrix(as.numeric(1:6), 2))
  before <- extSoftVersion()[["BLAS"]]
  if (grepl("libopenblas_zig", before, fixed = TRUE)) stop("the base has the OpenBLAS add-on's file: ", before)
  put("openblas")
  stopifnot(identical(sum(crossprod(matrix(as.numeric(1:6), 2))), 225), identical(extSoftVersion()[["BLAS"]], before))
  cat("openblas arrived: this session keeps ", basename(before), ", the next one takes the add-on's file\n", sep = "")
}
cat("add-ons in a running session OK\n")
