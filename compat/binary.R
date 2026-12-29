# compat/binary.R: binary packages from source tarballs, built so that a
# second build gives the same bytes (compat/README.md, "Binary packages";
# feat-just-works P54, F64). Base R only.
#
# Usage: Rscript compat/binary.R --src=DIR --out=DIR [options] [PACKAGE ...]
#   --src=DIR    source tarballs (<package>_<version>.tar.gz): the packages
#                to build and every dependency that R does not bring itself
#   --out=DIR    the result: the binaries, binaries.tsv (one row a binary,
#                with its sha256), build-info.txt and logs/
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
known <- c("src", "out", "work", "jobs", "stamp", "check", "keep-work")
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
src <- normalizePath(src, winslash = "/")
dir.create(out, recursive = TRUE, showWarnings = FALSE); out <- normalizePath(out, winslash = "/")
say <- function(...) message(format(Sys.time(), "%H:%M:%S", tz = "UTC"), " ", ...)

# GNU tar, for unpacking and for the binary tarball (unix)
tarprog <- "internal"
if (!windows) {
  tarprog <- Sys.which("tar")
  v <- if (nzchar(tarprog)) tryCatch(system2(tarprog, "--version", stdout = TRUE, stderr = FALSE), error = function(e) "") else ""
  if (!any(grepl("GNU tar", v, fixed = TRUE)))
    stop("the tar on the PATH is not GNU tar: the archive needs its --sort, --mtime and --owner options", call. = FALSE)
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
  for (f in c("Rprofile", "Renviron", "Makevars")) file.create(file.path(work, f))
}

# The sources: unpacked under <work>/src, read from their DESCRIPTION
unpack <- function() {
  tarballs <- list.files(src, "_.*\\.tar\\.gz$", full.names = TRUE)
  if (!length(tarballs)) stop("no source tarballs in ", src, call. = FALSE)
  for (f in tarballs) if (utils::untar(f, exdir = file.path(work, "src"), tar = tarprog) != 0L) stop("cannot unpack ", f, call. = FALSE)
  dirs <- list.files(file.path(work, "src"))
  fields <- c("Package", "Version", "Packaged", "Date/Publication", "Depends", "Imports", "LinkingTo")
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

# One package: R CMD INSTALL --build of its unpacked source, in a worker
build_one <- function(job) {
  tmp <- file.path(job$work, "tmp", job$package); dir.create(tmp, showWarnings = FALSE)
  epoch <- as.integer(as.POSIXct(job$stamp, tz = "UTC"))
  Sys.setenv(TMPDIR = tmp, TMP = tmp, TEMP = tmp, TZ = "UTC", SOURCE_DATE_EPOCH = epoch,
             R_LIBS = file.path(job$work, "lib"), R_LIBS_USER = "NULL",
             R_PROFILE_USER = file.path(job$work, "Rprofile"), R_ENVIRON_USER = file.path(job$work, "Renviron"),
             R_MAKEVARS_USER = file.path(job$work, "Makevars"))
  Sys.unsetenv(c("MAKEFLAGS", "MFLAGS", "R_INSTALL_TAR", "TAR_OPTIONS"))
  owd <- setwd(file.path(job$work, "out")); on.exit(setwd(owd))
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
      job <- list(package = p, stamp = d[p, "stamp"], work = work, logs = logs, windows = windows, tar = tarprog)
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
  utils::write.table(rows, file.path(dest, "binaries.tsv"), sep = "\t", quote = FALSE, row.names = FALSE, na = "")
  # what the binaries can hold beside their source: R, its paths, the compilers
  mk <- function(v) tryCatch(system2(file.path(R.home("bin"), "R"), c("CMD", "config", v), stdout = TRUE, stderr = FALSE), error = function(e) "?")
  writeLines(c(paste("R:", R.version.string), paste("platform:", R.version$platform), paste("R home:", R.home()),
               paste("build path:", work), paste("CC:", mk("CC")), paste("FC:", mk("FC")), paste("LDFLAGS:", mk("LDFLAGS")),
               if (windows) paste("zip:", Sys.which("zip")) else paste("tar:", v[1])), file.path(dest, "build-info.txt"))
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

first <- build_all(out)
status <- if (any(first$state != "ok")) 2L else 0L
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
