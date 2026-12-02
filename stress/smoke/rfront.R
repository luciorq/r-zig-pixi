# rfront (row smoke `@rfront.R`, b15-stress ST8): what the package's
# configure (configure.win) recorded from R's front ends, started from the
# shell R CMD INSTALL ran it with, and the value its Makevars' $(shell
# Rscript ...) compiled in. The lines R_HOME names are checked: R CMD
# config CC answers, Rscript sees this R's home and arch, R --slave
# prints, and Rscript gets the first three arguments as given (the last,
# /c/d, is the shell's to convert: MSYS2 and busybox differ, printed
# only). R and Rscript by bare name (PATH) and the shell are printed only.
x <- rfront::front_ends()
print(x)
rh <- normalizePath(R.home(), winslash = "/")
args <- strsplit(x[["args"]], "|", fixed = TRUE)[[1]]
ok <- c(config_cc = nzchar(x[["config_cc"]]),
        rscript_rhome = identical(x[["rscript_rhome"]], rh),
        rscript_vanilla = identical(x[["rscript_vanilla"]], R.version$arch),
        r_slave = identical(x[["r_slave"]], "a b"),
        args = identical(args[1:3], c("x y", "C:/a/b", "-Ic:/z")),
        makevars_shell = identical(rfront::rf(), 2L))
if (.Platform$OS.type == "windows")
  ok <- c(ok, rscript_exe = identical(x[["rscript_exe"]], rh), r_exe = identical(x[["r_exe"]], "a b"),
          rterm_exe = identical(x[["rterm_exe"]], "a b"))
print(ok)
all(ok)
