# compat/binary.R: binary packages from source tarballs, built so that a
# second build gives the same bytes (compat/README.md, "Binary packages";
# feat-just-works P54, F64). Base R only.
#
# Usage: Rscript compat/binary.R --src=DIR --out=DIR [options] [PACKAGE ...]
#   --src=DIR    source tarballs (<package>_<version>.tar.gz): the packages
#                to build and every dependency that R does not bring itself,
#                one version of each (two stop the run).
#                Files with other names are left alone
#   --out=DIR    the result: the binaries, binaries.tsv (one row a binary,
#                with its sha256), sources.tsv (one row a tarball: where it
#                is from, its sha256), environment.tsv (the conda packages
#                the binaries can hold parts of), zig-libs-manifest.tsv (R's
#                own copy), build-info.txt and logs/. compat/notices.py
#                reads them
#   --sources=FILE  a table with the columns package, version, url, sha256:
#                the tarballs' addresses. Default: sources.tsv in --src or
#                beside it. Without a row there, a package whose DESCRIPTION
#                says `Repository: CRAN` gets CRAN's address
#   --work=DIR   the build path (default /tmp/rz-bin, on Windows C:/rz-bin).
#                The binaries hold it, so "the same bytes" is promised for
#                one build path. It is emptied at the start and removed at
#                the end.
#   --jobs=N     packages built at once (default 4)
#   --stamp=TIME one build time for every package, "YYYY-MM-DD HH:MM:SS" in
#                UTC. Default: each package's own `Packaged:` time, so a
#                binary depends on its source and on nothing of the run.
#   --check      build everything twice and compare; exit status 1 when a
#                binary differs, with the names of the files inside that do
#   --keep-work  leave the build path in place at the end
#   --commit=SHA the commit of r-zig that this script is of, for build-info.txt
#                and the notices. Default: git's answer, when nothing in compat/
#                differs from it
#   --allow-home for tests only: allow a build path, an R or an environment
#                below a home directory, whose owner the binaries then name
#   PACKAGE ...  build these and what they need; default: all of --src
#
# What makes the second build the same (each measured, F64):
#   1. `R CMD INSTALL --built-timestamp=`: the time in DESCRIPTION's Built
#      field and in Meta/package.rds.
#   2. The source is unpacked first and installed from that directory. Given
#      a tarball, INSTALL unpacks it under a random name, which the help
#      files and Fortran objects then hold.
#   3. The archive is made again from the installed files: by GNU tar in
#      name order with the build time on every file, owner 0 and a fixed
#      mode, compressed by R itself; on Windows by zip in name order with
#      the build time on every file. INSTALL's own archive holds each
#      file's time of installation and its owner, and a gzip program can
#      add the time of day (macOS's does).
#   4. One build path, one library path below it, an own TMPDIR, no user
#      profile, environment file or Makevars, TZ=UTC.
# What keeps the build machine's directories out (`settings` below; README.md,
# "No private paths"): no run path into the environment (R_ZIG_ENV_RPATH=0) or
# into cmake's build directory, no debug information in what cmake builds, two
# packages with a Makevars of their own. build-info.txt names the files that
# hold the path of R, of its environment or of the build all the same. None of
# them lies in a home directory: the run stops otherwise. A run path into one
# of them makes the exit status 2: on a shared machine another user can put a
# library there.
# What keeps the network out: download.file() fails in an R that reads the
# user's profile, as Rscript does in a configure script. openssl would take
# today's list of certificates from curl.se, which its tarball does not have and
# its licence does not name. Not stopped: R --vanilla, curl, wget. notices.py
# refuses an installed file that came so; one that was compiled in it cannot see.
# rzig's own fetch of zig-* libraries is off too, by the Makevars of (4): each
# library that a package needs has to be in the environment.
# Not covered, and measured (F69, F70): the path of R itself and of the
# libraries it links, which a few packages hold (a compiler's path that a
# configure script writes down, debug information); build-info.txt records
# them. And what a package takes from the process or the clock by itself.
#
# Run it with the R to build for, in the environment that R compiles in
# (stress/README.md, "Run it locally").

argv <- commandArgs(trailingOnly = TRUE)
opt <- function(name, default = NULL) {
  hit <- grep(paste0("^--", name, "(=|$)"), argv, value = TRUE)
  if (!length(hit)) return(default)
  v <- sub(paste0("^--", name, "=?"), "", hit[[length(hit)]])
  if (nzchar(v)) v else TRUE
}
flags <- grep("^--", argv, value = TRUE)
known <- c("src", "out", "work", "jobs", "stamp", "check", "keep-work", "sources", "allow-home", "commit")
bad <- setdiff(sub("=.*", "", sub("^--", "", flags)), known)
if (length(bad)) stop("unknown option: ", paste(bad, collapse = " "), call. = FALSE)
want <- setdiff(argv, flags)
windows <- .Platform$OS.type == "windows"
src <- opt("src"); out <- opt("out")
if (!is.character(src) || !is.character(out)) stop("usage: binary.R --src=DIR --out=DIR [options] [PACKAGE ...]", call. = FALSE)
work <- opt("work", if (windows) "C:/rz-bin" else "/tmp/rz-bin")
jobs <- as.integer(opt("jobs", "4")); check <- isTRUE(opt("check")); keep <- isTRUE(opt("keep-work"))
stamp_all <- opt("stamp")
if (is.character(stamp_all) && is.na(as.POSIXct(stamp_all, tz = "UTC", format = "%Y-%m-%d %H:%M:%S")))
  stop("--stamp is not \"YYYY-MM-DD HH:MM:SS\": ", stamp_all, call. = FALSE)
# The scripts that built a binary belong to its source: which commit they are of
commit <- opt("commit")
if (is.null(commit)) {
  here <- dirname(normalizePath(sub("^--file=", "", grep("^--file=", commandArgs(), value = TRUE)[1L]), winslash = "/", mustWork = FALSE))
  git <- function(...) tryCatch(suppressWarnings(system2("git", c("-C", shQuote(here), ...), stdout = TRUE, stderr = FALSE)), error = function(e) NULL)
  commit <- c(git("rev-parse", "HEAD"), "none: not a git checkout")[1L]
  if (length(git("status", "--porcelain", "--", "."))) commit <- "none: compat/ has changes that are in no commit"
} else if (!grepl("^[0-9a-f]{40}$", commit)) stop("--commit is a whole commit id, 40 digits", call. = FALSE)
src <- normalizePath(src, winslash = "/")
dir.create(out, recursive = TRUE, showWarnings = FALSE); out <- normalizePath(out, winslash = "/")
say <- function(...) message(format(Sys.time(), "%H:%M:%S", tz = "UTC"), " ", ...)

# The environments the packages are compiled against: R's own (R is in its
# lib/R, on Windows in Library/lib/R) and those that rzig is told of
roots <- c(R = file.path(R.home(), if (windows) "../../.." else "../.."),
           R_ZIG_EXTRA_ENV = Sys.getenv("R_ZIG_EXTRA_ENV"), R_ZIG_TOOLCHAIN_ENV = Sys.getenv("R_ZIG_TOOLCHAIN_ENV"))
roots <- roots[nzchar(roots)]
roots[] <- normalizePath(roots, winslash = "/", mustWork = FALSE)
# rzig's cache of fetched zig-* libraries, which counts when it holds some (an
# earlier R CMD INSTALL fetched them): a header from there can leave its path in
# a binary like one of the environment
cached <- file.path(Sys.getenv("XDG_CACHE_HOME", if (windows) Sys.getenv("LOCALAPPDATA") else path.expand("~/.cache")), "r-zig", "zig-libs",
                    paste0(R.version$arch, if (windows) "-windows-gnu" else if (Sys.info()[["sysname"]] == "Darwin") "-macos" else "-linux-gnu"))
if (length(Sys.glob(file.path(cached, ".rzlibs", "*.rec")))) roots <- c(roots, "rzig's cache of libraries (set XDG_CACHE_HOME)" = normalizePath(cached, winslash = "/"))

# No private paths: the binaries can hold the build path, R's and the
# environment's. A home directory names its owner to everyone who installs them.
private <- function(path) {
  p <- unique(c(path, normalizePath(path, winslash = "/", mustWork = FALSE)))
  home <- normalizePath(path.expand("~"), winslash = "/", mustWork = FALSE)
  user <- Sys.info()[["user"]]
  name <- paste0("(^|[^[:alnum:]])", gsub("([^[:alnum:]])", "\\\\\\1", user), "([^[:alnum:]]|$)")
  any(grepl("^(/var)?/(home|Users)/[^/]|^/root(/|$)|^[A-Za-z]:[/\\\\](Users|Documents and Settings)[/\\\\].", p, ignore.case = windows)) ||
    (nchar(home) > 3L && any(startsWith(paste0(p, "/"), paste0(home, "/")))) ||
    (nchar(user) > 2L && !user %in% c("root", "runner", "unknown") && any(grepl(name, p, ignore.case = TRUE)))
}
places <- c("the build path (--work)" = work, "R" = normalizePath(R.home(), winslash = "/"), stats::setNames(roots, ifelse(grepl("^R", names(roots)), paste("the environment of", names(roots)), names(roots))))
bad <- places[vapply(places, private, NA)]
if (length(bad) && !isTRUE(opt("allow-home")))
  stop("in a home directory, or with this user's name in it, and the binaries can hold it:\n", paste0("  ", names(bad), ": ", bad, collapse = "\n"),
       "\nPut it elsewhere, such as /tmp/rz-env and /tmp/rz-bin (--allow-home: for a test).", call. = FALSE)

# GNU tar, for unpacking and for the binary tarball (unix)
tarprog <- "internal"
if (!windows) {
  tarprog <- Sys.which("tar")
  v <- if (nzchar(tarprog)) tryCatch(system2(tarprog, "--version", stdout = TRUE, stderr = FALSE), error = function(e) "") else ""
  if (!any(grepl("GNU tar", v, fixed = TRUE)))
    stop("the tar on the PATH is not GNU tar: the archive needs its --sort, --mtime and --owner options", call. = FALSE)
}

# Two of the `settings` below are variables that cmake reads from 3.22 on. An
# older one ignores them without a word
cmake <- Sys.which("cmake")
if (nzchar(cmake)) {
  v2 <- tryCatch(suppressWarnings(system2(cmake, "--version", stdout = TRUE, stderr = FALSE)), error = function(e) "")
  v2 <- regmatches(v2, regexpr("[0-9]+([.][0-9]+)+", v2))[1L]
  if (is.na(v2) || numeric_version(v2) < "3.22")
    stop("cmake ", v2, " (", cmake, ") is too old: 3.22 is needed, or RcppParallel gets a run path into the build path.",
         "\nAdd `cmake = \">=3.22\"` to the environment.", call. = FALSE)
}

# The build path. It is ours alone: a directory someone else made is refused.
fresh_work <- function() {
  if (file.exists(work)) {
    if (!windows && !identical(file.info(work)$uid, file.info(out)$uid))
      stop("the build path ", work, " belongs to another user", call. = FALSE)
    unlink(work, recursive = TRUE, force = TRUE)
    if (file.exists(work)) stop("cannot empty the build path ", work, call. = FALSE)
  }
  if (!dir.create(work, recursive = TRUE, mode = "0700")) stop("cannot make the build path ", work, call. = FALSE)
  for (d in c("src", "lib", "tmp", "out")) dir.create(file.path(work, d))
  # a link in the path counts only now that it is there, and the binaries hold what it leads to
  if (private(work) && !isTRUE(opt("allow-home"))) {
    unlink(work, recursive = TRUE, force = TRUE)
    stop("the build path ", work, " leads into a home directory, and the binaries can hold it: ", normalizePath(dirname(work), winslash = "/"), call. = FALSE)
  }
  for (f in c("Renviron", "Makevars")) file.create(file.path(work, f))
  # no download: an unknown method is an error, which openssl takes for a machine without a network
  writeLines("options(download.file.method = \"none: compat/binary.R\")", file.path(work, "Rprofile"))
  # for `settings` below
  writeLines(c("if(EXISTS \"$ENV{R_ZIG_CMAKE_TOOLCHAIN_FILE}\")", "  include(\"$ENV{R_ZIG_CMAKE_TOOLCHAIN_FILE}\")", "endif()",
               "set(CMAKE_BUILD_WITH_INSTALL_RPATH ON CACHE BOOL \"\" FORCE)"), file.path(work, "no-rpath.cmake"))
  writeLines(c("#!/bin/sh", "nc-config \"$@\" | sed 's/-L[^ ]*//g'"), file.path(work, "nc-config")); Sys.chmod(file.path(work, "nc-config"), "0755")
}

# The sources: unpacked under <work>/src, read from their DESCRIPTION
unpack <- function() {
  tarballs <- list.files(src, "^[A-Za-z][A-Za-z0-9.]*_[0-9][0-9.-]*\\.tar\\.gz$", full.names = TRUE)
  if (!length(tarballs)) stop("no source tarballs in ", src, call. = FALSE)
  p <- sub("_.*", "", basename(tarballs))            # both would go into one directory, and into one binary
  if (length(two <- basename(tarballs)[p %in% p[duplicated(p)]]))
    stop("more than one version of a package in ", src, ": ", paste(two, collapse = " "), ". Keep one of each", call. = FALSE)
  for (f in tarballs) if (utils::untar(f, exdir = file.path(work, "src"), tar = tarprog) != 0L) stop("cannot unpack ", f, call. = FALSE)
  dirs <- list.files(file.path(work, "src"))
  fields <- c("Package", "Version", "Packaged", "Date/Publication", "Depends", "Imports", "LinkingTo", "Repository")
  d <- do.call(rbind, lapply(dirs, function(p) read.dcf(file.path(work, "src", p, "DESCRIPTION"), fields = fields)))
  d <- as.data.frame(d, stringsAsFactors = FALSE)
  if (any(d$Package != dirs)) stop("a tarball's directory is not its package's name: ", paste(dirs[d$Package != dirs], collapse = " "), call. = FALSE)
  rownames(d) <- d$Package
  d
}
# a package's build time: --stamp, or Packaged, or Date/Publication
stamp_of <- function(d) {
  if (is.character(stamp_all)) return(rep(stamp_all, nrow(d)))
  t <- sub(";.*", "", d$Packaged); t[is.na(t)] <- d$`Date/Publication`[is.na(t)]
  t <- sub(" UTC$", "", trimws(t))
  p <- as.POSIXct(t, tz = "UTC", format = "%Y-%m-%d %H:%M:%S")
  if (anyNA(p)) stop("no build time (Packaged, Date/Publication) for: ", paste(d$Package[is.na(p)], collapse = " "), "; give --stamp", call. = FALSE)
  format(p, "%Y-%m-%d %H:%M:%S")
}
# what each package needs from the set, and its level: one above the highest
# of its dependencies
plan <- function(d) {
  base <- rownames(utils::installed.packages(lib.loc = .Library))
  needs <- lapply(seq_len(nrow(d)), function(i) {
    x <- unlist(strsplit(paste(stats::na.omit(unlist(d[i, c("Depends", "Imports", "LinkingTo")])), collapse = ","), ","))
    x <- unique(trimws(sub("\\(.*", "", x))); setdiff(x[nzchar(x)], c("R", d$Package[i]))
  })
  names(needs) <- d$Package
  todo <- if (length(want)) want else d$Package
  if (length(miss <- setdiff(todo, d$Package))) stop("no source for: ", paste(miss, collapse = " "), call. = FALSE)
  repeat { more <- setdiff(intersect(unlist(needs[todo]), d$Package), todo); if (!length(more)) break; todo <- c(todo, more) }
  gone <- setdiff(unlist(needs[todo]), c(d$Package, base))
  if (length(gone)) stop("needed and neither in --src nor in R's library: ", paste(sort(gone), collapse = " "), call. = FALSE)
  level <- stats::setNames(rep(NA_integer_, length(todo)), todo)
  repeat {
    open <- names(level)[is.na(level)]; if (!length(open)) break
    ready <- open[vapply(open, function(p) !anyNA(level[intersect(needs[[p]], todo)]), NA)]
    if (!length(ready)) stop("a dependency cycle among: ", paste(open, collapse = " "), call. = FALSE)
    for (p in ready) level[p] <- 1L + max(0L, level[intersect(needs[[p]], todo)])
  }
  list(level = level, needs = lapply(needs[todo], intersect, todo))
}

# Settings for every package, beside build_one's own:
#   R_ZIG_ENV_RPATH=0      no run path into the build environment. Another R of
#                          the same build finds what a package needs (libomp,
#                          R's own libraries) by itself.
#   CMAKE_BUILD_TYPE       cmake's default for a project that names none:
#                          RcppParallel's TBB takes RelWithDebInfo, whose debug
#                          information names zig's directory 460 times.
#   CMAKE_TOOLCHAIN_FILE   linux, macOS: r-zig's own, and no run path into
#                          cmake's build directory (RcppParallel's
#                          libtbbmalloc_proxy), only the one that the project
#                          names for the installed library. CMAKE_SKIP_RPATH
#                          would drop that too, and on macOS in some projects
#                          the @rpath in the library's own name.
#   NC_CONFIG              linux, macOS: a nc-config without its -L, which the
#                          configure scripts of ncdf4 and gdalcubes turn into
#                          run paths. rzig finds the library without it.
settings <- c(R_ZIG_ENV_RPATH = "0", CMAKE_BUILD_TYPE = "Release",
              if (!windows) c(CMAKE_TOOLCHAIN_FILE = file.path(work, "no-rpath.cmake"), NC_CONFIG = file.path(work, "nc-config")))
# One package: R CMD INSTALL --build of its unpacked source, in a worker
build_one <- function(job) {
  tmp <- file.path(job$work, "tmp", job$package); dir.create(tmp, showWarnings = FALSE)
  epoch <- as.integer(as.POSIXct(job$stamp, tz = "UTC"))
  do.call(Sys.setenv, as.list(job$settings)); on.exit(Sys.unsetenv(setdiff(names(job$settings), job$common)))
  Sys.setenv(TMPDIR = tmp, TMP = tmp, TEMP = tmp, TZ = "UTC", SOURCE_DATE_EPOCH = epoch,
             R_LIBS = file.path(job$work, "lib"), R_LIBS_USER = "NULL",
             R_PROFILE_USER = file.path(job$work, "Rprofile"), R_ENVIRON_USER = file.path(job$work, "Renviron"),
             R_MAKEVARS_USER = file.path(job$work, "Makevars"))
  Sys.unsetenv(c("MAKEFLAGS", "MFLAGS", "R_INSTALL_TAR", "TAR_OPTIONS"))
  if (length(job$makevars)) {
    mk <- file.path(job$work, paste0("Makevars-", job$package)); writeLines(job$makevars, mk)
    path <- Sys.getenv("PATH"); on.exit(Sys.setenv(PATH = path), add = TRUE)
    Sys.setenv(R_MAKEVARS_USER = mk, PATH = paste(file.path(R.home("bin"), "toolchain"), path, sep = .Platform$path.sep))
  }
  owd <- setwd(file.path(job$work, "out")); on.exit(setwd(owd), add = TRUE)
  log <- file.path(job$logs, paste0(job$package, ".log"))
  rc <- system2(file.path(R.home("bin"), "R"),
                c("CMD", "INSTALL", "--build", paste0("--library=", file.path(job$work, "lib")),
                  shQuote(paste0("--built-timestamp=", job$stamp, " UTC")), file.path(job$work, "src", job$package)),
                stdout = log, stderr = log)
  unlink(tmp, recursive = TRUE, force = TRUE)
  # The archive again, from the installed files: INSTALL's own holds each
  # file's time of installation and its owner, and a gzip program may add
  # the time of day. Name order, the build time on every file, owner 0;
  # compressed by R itself, which writes no time.
  if (rc == 0L) {
    lib <- file.path(job$work, "lib")
    z <- list.files(getwd(), paste0("^", job$package, "_"), full.names = TRUE)
    if (length(z) != 1L) return(1L)
    all <- list.files(file.path(lib, job$package), recursive = TRUE, all.files = TRUE, include.dirs = TRUE, full.names = TRUE)
    Sys.setFileTime(c(all, file.path(lib, job$package)), .POSIXct(epoch, tz = "UTC"))
    unlink(z); setwd(lib); plog <- sub("\\.log$", ".pack.log", log)
    if (job$windows) {
      files <- sort(file.path(job$package, list.files(job$package, recursive = TRUE, all.files = TRUE)), method = "radix")
      rc <- system2(Sys.which("zip"), c("-9Xq", shQuote(z), "-@"), input = files, stdout = plog, stderr = plog)
    } else {
      t <- file.path(job$work, "tmp", paste0(job$package, ".tar"))
      rc <- system2(job$tar, c("--sort=name", paste0("--mtime=@", epoch), "--owner=0", "--group=0", "--numeric-owner", "--format=gnu",
                               "--mode=u=rwX,go=rX,a-s", "-cf", shQuote(t), job$package), stdout = plog, stderr = plog)
      if (rc == 0L) {
        con <- if (grepl("\\.xz$", z)) xzfile(z, "wb", compression = 9) else gzfile(z, "wb", compression = 9)
        writeBin(readBin(t, "raw", file.size(t)), con); close(con)
      }
      unlink(t)
    }
    if (rc == 0L && !length(readLines(plog, n = 1L, warn = FALSE))) unlink(plog)
  }
  rc
}
# Where each tarball is from: --sources, else CRAN for a package that says so
source_rows <- function(d) {
  tab <- opt("sources")
  if (is.null(tab)) tab <- Filter(file.exists, file.path(c(src, dirname(src)), "sources.tsv"))[1L]
  else if (!is.character(tab) || !file.exists(tab)) stop("--sources: no such file: ", tab, call. = FALSE)
  known <- if (!is.na(tab)) utils::read.delim(tab, colClasses = "character", quote = "", na.strings = "") else NULL
  f <- paste0(d$Package, "_", d$Version, ".tar.gz")
  rows <- data.frame(package = d$Package, version = d$Version, url = "", sha256 = unname(tools::sha256sum(file.path(src, f))), stringsAsFactors = FALSE)
  if (anyNA(rows$sha256)) stop("a tarball is not named <package>_<version>.tar.gz: ", paste(d$Package[is.na(rows$sha256)], collapse = " "), call. = FALSE)
  i <- match(paste(rows$package, rows$version), paste(known$package, known$version))
  other <- !is.na(i) & known$sha256[i] != rows$sha256
  if (any(other)) stop("not the tarball that ", tab, " names (sha256): ", paste(f[other], collapse = " "), call. = FALSE)
  rows$url <- ifelse(!is.na(i), known$url[i], ifelse(d$Repository %in% "CRAN", paste0("https://cran.r-project.org/src/contrib/", f), ""))
  if (any(none <- is.na(rows$url) | !nzchar(rows$url))) { rows$url[none] <- ""; say("no address known (--sources) for: ", paste(rows$package[none], collapse = " ")) }
  rows[order(rows$package), ]
}
# The conda packages whose code can be in a binary: the zig-* libraries, the
# compilers and r-zig itself, by the records of the environments and of rzig's
# cache of libraries, in the order rzig searches them.
environment_rows <- function() {
  field <- function(x, k) { m <- regmatches(x, regexec(paste0("\"", k, "\"\\s*:\\s*\"([^\"]*)\""), x))[[1L]]; if (length(m)) m[2L] else "" }
  one <- function(f) {
    x <- sub("\"(files|paths_data)\"\\s*:.*", "", paste(readLines(f, warn = FALSE), collapse = "\n"))
    vapply(c(package = "name", version = "version", build = "build", file = "fn", sha256 = "sha256", url = "url"), function(k) field(x, k), "")
  }
  m <- unlist(lapply(roots, function(r) Sys.glob(file.path(r, "conda-meta", "*.json"))), use.names = FALSE)
  rows <- lapply(m[grepl("^(r-zig|zig|flang|llvm-openmp|rust)", basename(m))], one)
  for (f in Sys.glob(file.path(cached, ".rzlibs", "*.rec"))) {
    h <- strsplit(readLines(f, n = 1L, warn = FALSE), "\t")[[1L]]; n <- sub("[.]conda$", "", h[1L])
    rows <- c(rows, list(c(package = sub("-[^-]+-[^-]+$", "", n), version = sub(".*-([^-]+)-[^-]+$", "\\1", n), build = sub(".*-", "", n), file = h[1L], sha256 = h[2L], url = "")))
  }
  rows <- if (length(rows)) as.data.frame(do.call(rbind, rows), stringsAsFactors = FALSE) else
    data.frame(package = character(), version = character(), build = character(), file = character(), sha256 = character(), url = character())
  rows[!duplicated(rows$package), ]
}
tsv <- function(x, f) utils::write.table(x, f, sep = "\t", quote = FALSE, row.names = FALSE, na = "")
mk <- function(v) tryCatch(system2(file.path(R.home("bin"), "R"), c("CMD", "config", v), stdout = TRUE, stderr = FALSE), error = function(e) "?")
# Packages that get lines of a Makevars, which make reads after the package's own:
#   data.table  writes `R CMD config CC` into a file that it installs (cc): the
#               compiler by its bare name. On Windows it installs its author's
#   askpass     Windows: links a program into inst/ without -s, and zig then
#               writes win-askpass.pdb beside it, which names the build's
#               directories
own_makevars <- list(data.table = if (!windows) paste("CC =", sub(paste0(R.home("bin"), "/toolchain/"), "", mk("CC"), fixed = TRUE)),
                     askpass = if (windows) "CFLAGS += -s")
# The run paths of a 64-bit ELF or Mach-O file: where the loader looks for the libraries that it needs
run_paths <- function(b) {
  int <- function(at, size = 4L) sum(as.numeric(b[at + seq_len(size)]) * 256^(seq_len(size) - 1))      # at: from 0, little-endian
  text <- function(at) { e <- at + 1; while (b[e] != 0) e <- e + 1; if (e == at + 1) "" else rawToChar(b[(at + 1):(e - 1)]) }
  magic <- paste(b[1:5], collapse = "")
  out <- character()
  if (magic == "7f454c4602") {                       # the dynamic section: DT_RPATH 15, DT_RUNPATH 29
    at <- int(40, 8L); size <- int(58, 2L); n <- int(60, 2L)
    for (h in at + size * (seq_len(n) - 1)) if (int(h + 4) == 6) {
      names <- int(at + size * int(h + 40) + 24, 8L)
      for (d in int(h + 24, 8L) + 16 * (seq_len(int(h + 32, 8L) / 16) - 1)) if (int(d, 8L) %in% c(15, 29)) out <- c(out, text(names + int(d + 8, 8L)))
    }
    out <- unlist(strsplit(out, ":", fixed = TRUE))
  } else if (substr(magic, 1L, 8L) == "cffaedfe") {  # LC_RPATH
    at <- 32
    for (i in seq_len(int(16))) { if (int(at) == 0x8000001c) out <- c(out, text(at + int(at + 8))); at <- at + int(at + 4) }
  }
  out
}
# And one that gets a variable: the configure script of openssl links
# libssl.so.3 by that name when the environment has it (python brings it), and
# the binary then needs a library that r-zig does not have. With AUTOBREW set it
# leaves that out.
own_env <- list(openssl = if (!windows) c(AUTOBREW = "no"))
# The installed files that hold the path of R, of an environment or of the build
# all the same: a byte search, which does not see into compressed R code and help
named <- function() {
  forms <- function(p) lapply(unique(c(p, gsub("/", "\\", p, fixed = TRUE), gsub("/", "\\\\", p, fixed = TRUE))), charToRaw)
  of <- list("the path of R or its environment" = forms(unique(c(roots, R.home(), normalizePath(R.home(), winslash = "/")))), "the build path" = forms(c(work, normalizePath(work, winslash = "/"))))
  f <- list.files(file.path(work, "lib"), recursive = TRUE, full.names = TRUE)
  if (!length(f)) return(character())
  hit <- vapply(f, function(x) {
    b <- readBin(x, "raw", file.size(x))
    got <- vapply(of, function(p) any(vapply(p, function(q) length(grepRaw(q, b, fixed = TRUE)) > 0L, NA)), NA)
    c(got, run = any(got) && any(grepl("^([A-Za-z]:)?/", run_paths(b))))
  }, logical(length(of) + 1L))
  rownames(hit)[nrow(hit)] <- "a run path to a directory of this machine"
  f <- substring(f, nchar(file.path(work, "lib")) + 2L)
  vapply(rownames(hit), function(n) paste0("files with ", n, ": ", if (any(hit[n, ])) paste(f[hit[n, ]], collapse = " ") else "none"), "")
}

build_all <- function(dest) {
  fresh_work()
  logs <- file.path(dest, "logs"); dir.create(logs, recursive = TRUE, showWarnings = FALSE)
  d <- unpack(); d$stamp <- stamp_of(d); pl <- plan(d)
  todo <- names(pl$level); state <- stats::setNames(rep("", length(todo)), todo)
  # The order: a package starts when all it needs is installed and a worker
  # is free. Of those that can start, the one with the most code to build in
  # itself and the longest chain of packages above it goes first, so that one
  # large package (duckdb) runs beside the others and nothing waits for a
  # whole level to end.
  code <- vapply(todo, function(p) sum(file.size(list.files(file.path(work, "src", p, c("src", "R")), recursive = TRUE, full.names = TRUE))), 0)
  weight <- code
  for (p in todo[order(-pl$level)]) {
    above <- todo[vapply(pl$needs[todo], function(n) p %in% n, NA)]
    weight[p] <- code[p] + max(0, weight[above])
  }
  tsv(source_rows(d[todo, ]), file.path(dest, "sources.tsv"))
  say(length(todo), " packages in ", max(pl$level), " levels, ", jobs, " at once, build path ", work)
  cl <- parallel::makeCluster(jobs); on.exit(parallel::stopCluster(cl))
  running <- rep(NA_character_, length(cl))
  repeat {
    repeat {
      lost <- todo[state == "" & vapply(pl$needs[todo], function(n) any(state[n] %in% c("failed", "dependency failed")), NA)]
      if (!length(lost)) break
      state[lost] <- "dependency failed"
    }
    ready <- setdiff(todo[state == "" & vapply(pl$needs[todo], function(n) all(state[n] == "ok"), NA)], running)
    ready <- ready[order(-weight[ready], ready)]
    free <- which(is.na(running))
    for (i in seq_len(min(length(ready), length(free)))) {
      p <- ready[i]; running[free[i]] <- p
      job <- list(package = p, stamp = d[p, "stamp"], work = work, logs = logs, windows = windows, tar = tarprog,
                  settings = c(settings, own_env[[p]]), common = names(settings), makevars = own_makevars[[p]])
      parallel:::sendCall(cl[[free[i]]], build_one, list(job))
    }
    if (all(is.na(running))) break
    r <- parallel:::recvOneResult(cl)
    p <- running[r$node]; running[r$node] <- NA_character_
    if (inherits(r$value, "try-error")) say(p, ": ", conditionMessage(attr(r$value, "condition")))
    state[p] <- if (identical(as.integer(r$value), 0L)) "ok" else "failed"
  }
  made <- list.files(file.path(work, "out"))
  file.copy(file.path(work, "out", made), dest, overwrite = TRUE)
  rows <- data.frame(package = todo, version = d[todo, "Version"], built = paste(d[todo, "stamp"], "UTC"), state = unname(state),
                     file = "", bytes = NA_real_, sha256 = "", stringsAsFactors = FALSE)
  for (i in which(state == "ok")) {
    f <- grep(paste0("^", todo[i], "_"), made, value = TRUE)
    if (length(f) != 1L) { rows$state[i] <- "no binary"; next }
    rows$file[i] <- f; rows$bytes[i] <- file.size(file.path(dest, f)); rows$sha256[i] <- unname(tools::sha256sum(file.path(dest, f)))
  }
  rows <- rows[order(rows$package), ]
  tsv(rows, file.path(dest, "binaries.tsv"))
  tsv(environment_rows(), file.path(dest, "environment.tsv"))
  manifest <- file.path(R.home("etc"), "zig-libs-manifest.tsv")       # from build 21 on
  if (file.exists(manifest)) file.copy(manifest, dest, overwrite = TRUE)
  # what the binaries can hold beside their source: R, its paths, the compilers
  held <- named()
  writeLines(c(paste("R:", R.version.string), paste("commit:", commit), paste("platform:", R.version$platform), paste("R home:", R.home()),
               paste("build path:", work), paste("CC:", mk("CC")), paste("FC:", mk("FC")), paste("LDFLAGS:", mk("LDFLAGS")),
               paste("settings:", paste0(names(settings), "=", settings, collapse = " ")),
               if (windows) paste("zip:", Sys.which("zip")) else paste("tar:", v[1]), held), file.path(dest, "build-info.txt"))
  for (l in held) say(l)
  run <- held["a run path to a directory of this machine"]
  if (!is.na(run) && !endsWith(run, ": none")) { bad_run <<- TRUE; say("THESE MUST NOT BE PUBLISHED: ", sub("^[^:]*: ", "", run)) }
  if (any(rows$state == "failed")) say("when a zig-* library is what is missing: add it to the environment. None is fetched here")
  say(sum(rows$state == "ok"), " of ", nrow(rows), " built", if (any(rows$state != "ok")) paste0("; not built: ",
      paste0(rows$package[rows$state != "ok"], " (", rows$state[rows$state != "ok"], ")", collapse = ", ")))
  if (!keep) unlink(work, recursive = TRUE, force = TRUE)
  rows
}
# the files inside two binaries of one name that are not the same bytes
inside <- function(a, b) {
  t <- tempfile("cmp"); on.exit(unlink(t, recursive = TRUE))
  sums <- lapply(c(a = a, b = b), function(f) {
    d <- file.path(t, basename(dirname(f)), "x"); dir.create(d, recursive = TRUE)
    if (grepl("\\.zip$", f)) utils::unzip(f, exdir = d) else utils::untar(f, exdir = d, tar = tarprog)
    n <- list.files(d, recursive = TRUE, all.files = TRUE)
    stats::setNames(tools::sha256sum(file.path(d, n)), n)
  })
  n <- union(names(sums$a), names(sums$b))
  n[is.na(sums$a[n]) | is.na(sums$b[n]) | sums$a[n] != sums$b[n]]
}

bad_run <- FALSE
first <- build_all(out)
status <- if (any(first$state != "ok") || bad_run) 2L else 0L
if (check) {
  second_dir <- file.path(out, "second")
  unlink(second_dir, recursive = TRUE); second <- build_all(second_dir)
  m <- merge(first[first$state == "ok", ], second[second$state == "ok", c("package", "file", "sha256")], by = "package", suffixes = c("", ".2"))
  same <- m$sha256 == m$sha256.2
  lines <- sprintf("%s\t%s", m$package, ifelse(same, "same", "DIFFERS"))
  for (i in which(!same)) {
    n <- inside(file.path(out, m$file[i]), file.path(second_dir, m$file.2[i]))
    lines[i] <- paste0(lines[i], "\t", if (length(n)) paste(n, collapse = " ") else "the same files inside: the archive itself differs")
  }
  writeLines(lines, file.path(out, "check.tsv"))
  say("check: ", sum(same), " of ", nrow(m), " binaries are the same bytes in a second build (", file.path(out, "check.tsv"), ")")
  for (l in lines[!same]) message("  ", gsub("\t", "  ", l))
  if (all(same) && nrow(m) == nrow(first)) unlink(second_dir, recursive = TRUE) else status <- max(status, 1L)
  if (!all(same)) status <- 1L
}
quit(status = status)
