## r-zig's test (recipe.yaml): the base with every add-on, the R people
## expect (runtime-capabilities RC-D6). capabilities() has it all, and
## each add-on's package is there. The add-ons' own tests check what
## each does. Run with Rscript.
caps <- capabilities()
want <- c("jpeg", "png", "tiff", "tcltk", "cairo", "NLS", "ICU", "iconv", "libcurl")
if (!all(caps[want])) stop("r-zig without: ", paste(want[!caps[want]], collapse = ", "))
stopifnot(!caps[["X11"]], !caps[["aqua"]],
          nzchar(system.file(package = "tcltk")),
          nzchar(system.file(package = "translations")))
f <- tempfile(fileext = ".png"); png(f); plot(1:10); invisible(dev.off())
stopifnot(file.size(f) > 1000)
suppressWarnings(library(tcltk))
stopifnot(startsWith(tclvalue(.Tcl("info patchlevel")), "8.6."))
cat("conda r-zig OK: ", paste(want, collapse = ", "), "\n", sep = "")
