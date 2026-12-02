## r-zig-native-tools, build 15's transitional package (b15 decisions
## ND-D1 a, ND-D2): build 14's opt-in native set (busybox-w32, GNU make,
## zip and pkgconf in R_HOME/bin/toolchain/native/, R_ZIG_NATIVE_TOOLS=1)
## is r-zig-build-tools itself since build 15, so the package has no files
## and depends on r-zig-build-tools: an env that added it keeps the tools,
## now in R_HOME/bin/toolchain/usr/bin, where R puts them on PATH without
## a variable. Build 16 drops it.
stopifnot(.Platform$OS.type == "windows")
## the caller's settings (pixi run, conda run, wheel-test; rattler-build's
## test env on win-64): one reset for every recipe test, test-env.R beside
## this file, which Rscript names as --file=<file> (an R before build 14:
## -f <file>; a space shows as ~+~) (b15-recipe SF2)
source(file.path(dirname(local({a <- commandArgs(FALSE)
    f <- c(sub("^--file=", "", grep("^--file=", a, value = TRUE)), a[which(a == "-f") + 1L])[1L]
    gsub("~+~", " ", f, fixed = TRUE)})), "test-env.R"))
tc <- file.path(R.home(), "bin", "toolchain")
usr_bin <- file.path(tc, "usr", "bin")
stopifnot(file.exists(file.path(usr_bin, c("busybox.exe", "sh.exe", "make.exe", "zip.exe", "pkg-config.exe"))),
          !dir.exists(file.path(tc, "native")))
cat("native tools: r-zig-native-tools brings r-zig-build-tools' busybox-w32, make, zip and pkg-config in usr/bin, no native/: ok\n")
