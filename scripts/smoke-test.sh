#!/usr/bin/env bash
# Quick functional test of the installed tree's R (env.sh's $PREFIX, what
# `pixi run build` installs).
# Exercises C paths, Fortran paths (BLAS/LAPACK/fft), and asserts the
# variant's capability profile, on every OS the same way (build.zig's
# variant table holds for Windows too, 2026-11-14): capabilities(), and
# what each capability does, since on Windows capabilities() reads only
# config.h (platform.c), not what grDevices and tcltk were built with:
#   - the bitmap devices draw a file where the variant has the format and
#     fail with R's warning or error where it does not (Windows: the
#     type = "windows" devices, winbitmap.c; unix: R's default type);
#   - tcltk: full loads it and runs Tcl; slim and minimal get the stub's
#     "Tcl/Tk support is not available";
#   - NLS: full translates a base message (German), where the locale lets
#     LANGUAGE work (a C locale does not; on Windows it always must);
#   - BLAS and LAPACK: sessionInfo() names the library that serves them,
#     on every OS (patch 0019): the provider R_ZIG_BLAS names (libRblas is
#     a dispatcher, b16 T7), else R's own libRblas-ref; LAPACK is R's own
#     Rlapack everywhere. The same results with R's own BLAS (a child R
#     with R_ZIG_BLAS=r), a provider that does not load (a message, R's
#     own), and R's xerbla_ error from a bad argument to R's own dgemm_;
#     R embedded in Python with libR loaded RTLD_LOCAL (embed-test.py).
#     With openblas, the CPU and the OpenBLAS core it chose (prints only;
#     b15-blas OB-2).
. "$(dirname "$0")/env.sh"

# R_TEST_R_BIN: another tree's R (unix bin/R; Windows
# R_HOME/bin$RARCH/Rscript.exe) instead of the installed tree's, which is
# also what zig-smoke.sh names. The program goes through a file, as in
# contract-test.sh: R's front end omits a `-e` expression over 10000
# bytes once bin/R has encoded it (spaces as `~+~`), with a warning and
# exit 0; this one grew past that, and passed without running
# (b15-blas F15).
smoke_r="$BUILD_DIR/smoke-$FLAVOR.R"
mkdir -p "$BUILD_DIR"
if [ "$OS" = windows ]; then
  R_BIN="${R_TEST_R_BIN:-$R_HOME_DIR/bin$RARCH/Rscript.exe}"
  run_r() { printf '%s\n' "$1" > "$smoke_r" && "$R_BIN" --vanilla "$smoke_r"; }
else
  R_BIN="${R_TEST_R_BIN:-$R_HOME_DIR/bin/R}"
  run_r() { printf '%s\n' "$1" > "$smoke_r" && "$R_BIN" --vanilla --quiet --no-echo --file="$smoke_r"; }
fi
test -x "$R_BIN" || { echo "error: $R_BIN not built yet — run 'pixi run build'" >&2; exit 1; }

echo "Smoke-testing variant: $VARIANT (R_ZIG_BLAS: ${R_ZIG_BLAS:-unset}, $OS)"
"$R_BIN" --version | head -3
echo

R_SMOKE_VARIANT="$VARIANT" run_r '
  # Fortran-backed numerics: LAPACK solve/qr, BLAS matmul, fft
  set.seed(1)
  m <- matrix(rnorm(64), 8, 8)
  stopifnot(max(abs(solve(m) %*% m - diag(8))) < 1e-9)
  stopifnot(abs(det(qr.R(qr(m)))) > 0)
  stopifnot(max(Mod(fft(fft(1:8), inverse = TRUE) / 8 - 1:8)) < 1e-9)
  # regex (pcre2), iconv, compression paths
  stopifnot(grepl("[0-9]+", "R 4", perl = TRUE),
            identical(memDecompress(memCompress("x")), charToRaw("x")))
  cat("numerics OK\n")

  # OpenMP parallel regions in R itself (slim and full; minimal runs the
  # serial code): colSums() (array.c, a region with 10 firstprivate
  # values, entered even with 1 thread) and dist() (stats distance.c, a
  # region only with more than 1 thread). Win-arm64 libomp builds have
  # broken regions with more than six shared values (feat-win-arm64).
  old <- .Internal(setMaxNumMathThreads(4L))
  for (nt in c(1L, 4L)) {
    invisible(.Internal(setNumMathThreads(nt)))
    x <- matrix(as.double(1:600), 20)
    stopifnot(identical(colSums(x), vapply(1:30, function(j) sum(x[, j]), 0)),
              identical(colMeans(x), colSums(x) / 20))
    d <- as.vector(dist(cbind(0:39 * 3, 0:39 * 4)))
    stopifnot(isTRUE(all.equal(d, unlist(lapply(1:39, function(j) 5 * seq_len(40 - j))))))
  }
  invisible(.Internal(setNumMathThreads(1L))); invisible(.Internal(setMaxNumMathThreads(old)))
  cat("OpenMP regions (colSums, dist) OK\n")

  windows <- .Platform$OS.type == "windows"
  caps <- capabilities()
  print(caps)

  # Every variant: iconv + libcurl (configure requires it); unix: no X11
  # or quartz. long.double is intentionally not asserted: on arm64 macOS
  # long double IS double (hardware fact; CRAN arm64 builds report FALSE).
  stopifnot(caps[["iconv"]], caps[["libcurl"]])
  # iconvlist(): the list of the converter R links, and no utils/iconvlist
  # file (build.zig installStaticTree; b15-hostleaks-small HL1)
  ic <- iconvlist()
  stopifnot(length(ic) > 100L, "UTF-8" %in% ic, !nzchar(system.file("iconvlist", package = "utils")))
  if (!windows) stopifnot(!caps[["X11"]], !caps[["aqua"]])
  cat("long.double:", caps[["long.double"]], "(informational)\n")

  # The variant table (build.zig variantFeatures), the same on every OS.
  variant <- Sys.getenv("R_SMOKE_VARIANT")
  full <- variant == "full"
  minimal <- variant == "minimal"
  want <- c(cairo = !minimal, png = !minimal, ICU = !minimal,
            tcltk = full, jpeg = full, tiff = full, NLS = full)
  have <- caps[names(want)]
  if (!identical(unname(have), unname(want))) {
    print(rbind(want = want, capabilities = have))
    stop("capabilities() do not match the variant ", variant)
  }

  # pdf() is grDevices own C code, no cairo involved: every variant.
  f <- tempfile(fileext = ".pdf")
  pdf(f); plot(1:10); invisible(dev.off())
  stopifnot(file.size(f) > 1000)
  if (!minimal) {
    # headless cairo graphics (Windows: winCairo.dll, loaded on first use)
    f <- tempfile(fileext = ".svg"); svg(f); plot(1:10); invisible(dev.off())
    g <- tempfile(fileext = ".png"); png(g, type = "cairo"); plot(1:10); invisible(dev.off())
    stopifnot(file.size(f) > 1000, file.size(g) > 1000)
    cat("cairo devices OK\n")
  }

  # The bitmap devices: a file where the variant has the format, the
  # warning or error from the device where it does not.
  draw <- function(dev, ext) {
    f <- tempfile(fileext = ext)
    msgs <- character()
    res <- tryCatch(withCallingHandlers({
      if (windows) dev(f, type = "windows") else dev(f)
      plot(1:10); invisible(dev.off()); "drawn"
    }, warning = function(w) {
      msgs <<- c(msgs, conditionMessage(w)); invokeRestart("muffleWarning")
    }), error = function(e) paste("error:", conditionMessage(e)))
    graphics.off()
    list(made = file.exists(f) && file.size(f) > 100, msgs = c(res, msgs))
  }
  for (fmt in c("png", "jpeg", "tiff")) {
    r <- draw(get(fmt), paste0(".", fmt))
    cat(sprintf("  %s(): %s [%s]\n", fmt, if (r$made) "file written" else "no file",
                paste(r$msgs, collapse = "; ")))
    if (r$made != want[[fmt]])
      stop(fmt, "() ", if (r$made) "wrote a file" else "wrote no file",
           ", but variant ", variant, if (want[[fmt]]) " has " else " has no ", fmt)
    # "drawn" alone: the device opened and closed without a word
    # (an error replaces "drawn"; a warning follows it)
    if (!r$made && identical(r$msgs, "drawn"))
      stop(fmt, "() wrote no file and gave no warning or error")
  }
  cat("bitmap devices OK\n")

  # tcltk: the real package (full) or the stub (slim, minimal)
  if (full) {
    suppressWarnings(library(tcltk))
    stopifnot(identical(tclvalue(.Tcl("expr {6*7}")), "42"))
    cat("tcltk OK: Tcl", tclvalue(.Tcl("info patchlevel")), "\n")
  } else {
    m <- tryCatch({ library(tcltk); "loaded" }, error = function(e) conditionMessage(e))
    if (!grepl("Tcl/Tk support is not available", m)) stop("library(tcltk): ", m)
    cat("tcltk stub OK:", m, "\n")
  }

  # NLS: a translated base message (full)
  if (full) {
    ok <- isTRUE(attr(suppressWarnings(Sys.setLanguage("de")), "ok"))
    msg <- tryCatch(log(-1), warning = function(w) conditionMessage(w))
    Sys.setLanguage("en")
    if (grepl("wurden erzeugt", msg)) {
      cat("NLS OK:", msg, "\n")
    } else if (windows) {
      stop("NLS: no German translation of a base message (", msg, ")")
    } else {
      cat("NLS: translation not checked: the locale", Sys.getlocale("LC_MESSAGES"),
          "ignores LANGUAGE (setLanguage ok:", ok, "); got:", msg, "\n")
    }
  }
  cat("capability profile OK for variant:", variant, "\n")

  cat("\nsessionInfo BLAS/LAPACK:\n")
  si <- sessionInfo(); cat(si$BLAS, "\n", si$LAPACK, "\n")
  # BLAS: the file that serves (patch 0019 asks the dispatcher), by
  # R_ZIG_BLAS: the reference libRblas-ref when unset or "r", OpenBLAS
  # for "openblas", vecLib for "accelerate", any library for a path.
  # LAPACK: Rlapack, R own, in every case (b16 T7). A path: the same file
  # as the one that serves, links resolved (b16 review1 finding 9).
  prov <- tolower(Sys.getenv("R_ZIG_BLAS"))
  own <- prov %in% c("", "r")
  blas_file <- sub(";.*$", "", si$BLAS)
  blas_ok <- if (own || prov %in% c("openblas", "accelerate")) {
    grepl(if (own) "Rblas-ref" else if (prov == "openblas") "openblas" else "libBLAS", basename(blas_file), ignore.case = TRUE)
  } else {
    identical(basename(normalizePath(Sys.getenv("R_ZIG_BLAS"), mustWork = FALSE)),
              basename(normalizePath(blas_file, mustWork = FALSE)))
  }
  if (!blas_ok ||
      !grepl("Rlapack", basename(si$LAPACK), ignore.case = TRUE))
    stop("sessionInfo() names BLAS ", dQuote(si$BLAS, FALSE), " and LAPACK ",
         dQuote(si$LAPACK, FALSE), " with R_ZIG_BLAS=", dQuote(prov, FALSE))
  # The same numbers as the reference BLAS (a child R with R_ZIG_BLAS=r),
  # and a provider that does not load: one message, then the reference.
  rs <- file.path(R.home("bin"), if (windows) "Rscript.exe" else "Rscript")
  child <- function(value, code) {
    f <- tempfile(fileext = ".R"); writeLines(code, f)
    old <- Sys.getenv("R_ZIG_BLAS", unset = NA)
    Sys.setenv(R_ZIG_BLAS = value)
    on.exit(if (is.na(old)) Sys.unsetenv("R_ZIG_BLAS") else Sys.setenv(R_ZIG_BLAS = old))
    suppressWarnings(system2(rs, c("--vanilla", shQuote(f)), stdout = TRUE, stderr = TRUE))
  }
  calc <- quote({
    set.seed(2); a <- matrix(rnorm(40000), 200)
    c(sum(crossprod(a)), sum(solve(crossprod(a) + diag(200), a[, 1])), sum(svd(a)$d))
  })
  mine <- eval(calc)
  ref <- as.numeric(tail(child("r", c(paste("v <-", paste(deparse(calc), collapse = "\n")),
                                       "cat(sprintf(\"%.17g\", v), sep = \"\\n\")")), 3L))
  if (!isTRUE(all.equal(mine, ref, tolerance = 1e-10)))
    stop("BLAS results differ from the reference: ", paste(mine, collapse = " "), " vs ", paste(ref, collapse = " "))
  cat("BLAS results agree with the reference (rel. diff", format(max(abs(mine - ref) / abs(ref)), digits = 3), ")\n")
  miss <- child(file.path(tempdir(), "no-such-blas", "libnoblas.so"), "cat(sessionInfo()$BLAS, \"\\n\")")
  if (!any(grepl("own BLAS instead", miss, fixed = TRUE)) || !any(grepl("Rblas-ref", miss)))
    stop("a provider that does not load: ", paste(miss, collapse = " | "))
  cat("a provider that does not load: message, then the reference\n")
  # xerbla_: a bad argument to the reference dgemm_ is an R error (xerbla_
  # of libR, R.dll), through the dispatcher.
  if (own) {
    f <- if (windows) file.path(R.home("bin"), "Rblas.dll") else
      list.files(R.home("lib"), "^libRblas[.](so|dylib)$", full.names = TRUE)[1L]
    dll <- dyn.load(f)
    # (.Fortran passes no hidden lengths: the routine name in the
    # message has stray bytes after it, as with the build 15 libRblas)
    e <- suppressWarnings(tryCatch(.Fortran("dgemm", "Z", "N", 1L, 1L, 1L, 1, 1, 1L, 1, 1L, 0, double(1), 1L,
                                            PACKAGE = dll[["name"]]), error = conditionMessage))
    if (!is.character(e) || !grepl("DGEMM", e, fixed = TRUE, useBytes = TRUE))
      stop("dgemm_ with a bad TRANSA: no xerbla_ error")
    cat("xerbla_:", iconv(e, "", "ASCII", sub = "?"), "\n")
  }

  # openblas: the CPU, and the core OpenBLAS chose for it (DYNAMIC_ARCH
  # builds print one; a build for one core prints none). A child R, as
  # OpenBLAS reads OPENBLAS_VERBOSE when it loads. Prints only: a CPU-
  # specific kernel fault (b14-openblas F1) is readable from a log only
  # with them (b15-blas OB-2).
  if (prov == "openblas") {
    cpu <- tryCatch(
      if (windows) {
        key <- paste("HARDWARE", "DESCRIPTION", "System", "CentralProcessor", "0", sep = "\\")
        # (a value of a type readRegistry() does not read sits there too)
        paste0(trimws(suppressWarnings(utils::readRegistry(key, "HLM"))$ProcessorNameString),
               " (", Sys.getenv("PROCESSOR_IDENTIFIER"), ")")
      } else if (file.exists("/proc/cpuinfo")) {
        l <- grep("^(model name|CPU part)", readLines("/proc/cpuinfo"), value = TRUE)
        sub("^[^:]*:[[:space:]]*", "", l[1L])
      } else {
        system2("/usr/sbin/sysctl", c("-n", "machdep.cpu.brand_string"), stdout = TRUE)
      }, error = function(e) paste("unknown:", conditionMessage(e)))
    cat("CPU:", cpu, "\n")
    old <- Sys.getenv("OPENBLAS_VERBOSE", unset = NA)
    Sys.setenv(OPENBLAS_VERBOSE = "2")
    out <- tryCatch(suppressWarnings(system2(
      file.path(R.home("bin"), "Rscript"),
      c("--vanilla", "-e", shQuote("invisible(crossprod(matrix(1, 64, 64)))")),
      stdout = TRUE, stderr = TRUE)), error = function(e) conditionMessage(e))
    if (is.na(old)) Sys.unsetenv("OPENBLAS_VERBOSE") else Sys.setenv(OPENBLAS_VERBOSE = old)
    core <- grep("Core:", out, value = TRUE)
    cat("OpenBLAS", if (length(core)) trimws(core[1L]) else "Core: none printed", "\n")
  }
'

# R embedded with libR loaded RTLD_LOCAL (Python's ctypes): the
# dispatcher's libRblas-ref finds xerbla_ by its own link to libR, not in
# the global scope (b16 review1 finding 1). unix; skipped without python3.
if [ "$OS" != windows ]; then
  if command -v python3 > /dev/null 2>&1; then
    rhome="$("$R_BIN" RHOME)"
    # (macOS: python3 in libR's arch, so an osx-64 tree on arm64 runs
    # it under Rosetta; the system's arch, not an env's coreutils one)
    py=python3; [ "$OS" = macos ] && py="/usr/bin/arch -$(lipo -archs "$rhome/lib/libR.dylib") python3"
    $py -I "$(dirname "$0")/embed-test.py" "$rhome"
  else
    echo "embed test: skipped (no python3)"
  fi
fi
echo "Smoke test passed ($OS/$VARIANT)."
