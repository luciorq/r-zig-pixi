# compat/make-list.R: the package lists of the CRAN-scale compatibility
# table (compat/README.md). It ranks every CRAN package that needs
# compilation by its downloads, adds the most-downloaded Bioconductor
# software packages that need compilation, and writes them in the format
# of stress/packages.tsv, so stress/stress.R runs them unchanged
# (STRESS_TSV). Base R only; it needs the network and installs nothing.
#
# Usage: Rscript compat/make-list.R [options]
#   --out=DIR      where to write (default compat/lists/<today, UTC>)
#   --core=N       the first list's CRAN packages, by rank (default 500)
#   --bioc=N       Bioconductor packages in the first list (default 50)
#   --shards=N     lists the rest is dealt into, by rank (default 16)
#   --core-shards=N  also write the first list as N lists, dealt by its
#                  order (default 0: none). For a hosted runner, where
#                  the whole first list does not fit one job: about 110
#                  targets a list
#   --period=P     cranlogs' period (default last-month)
#   --timeout=M    install timeout of a row, minutes (default 30)
#   --from=DIR     read the inputs kept in DIR/raw (an earlier run's)
#                  in place of the network: the same lists come out
# Writes:
#   rank.tsv       every ranked package: source, rank, downloads, version
#   core.tsv       ranks 1 to --core and the Bioconductor packages
#   core-NN.tsv    the same rows in --core-shards lists (every Nth row)
#   rest-NN.tsv    the other ranks, dealt round-robin
#   INPUTS         what was read: URLs, the period's dates, counts
#   raw/           the files read, so --from reproduces the lists. Not
#                  named inputs/: on Windows and macOS that is INPUTS
#
# A package that has a row in stress/packages.tsv keeps that row's
# sysdeps, env, timeout, expect and smoke (its first row without a
# `:variant` suffix); every other row has no sysdeps, expect ? and the
# smoke TRUE (load, unload, a clean exit). One exception: a CRAN package whose
# SystemRequirements name cargo or rustc gets the sysdeps of the Rust rows
# of stress/packages.tsv (rust@linux rust@macos), so those legs have a Rust
# to build it with; on Windows it needs a Rust from outside (stress.R
# --rust).

argv <- commandArgs(trailingOnly = TRUE)
opt <- function(name, default) {
  hit <- grep(paste0("^--", name, "="), argv, value = TRUE)
  if (length(hit)) sub(paste0("^--", name, "="), "", hit[[length(hit)]]) else default
}
known <- c("out", "core", "bioc", "shards", "core-shards", "period", "timeout", "from")
bad <- setdiff(sub("=.*", "", sub("^--", "", argv)), known)
if (length(bad)) stop("unknown option: ", paste(bad, collapse = " "), call. = FALSE)
ca <- commandArgs()
script <- normalizePath(sub("^--file=", "", grep("^--file=", ca, value = TRUE))[1], winslash = "/")
repo <- dirname(dirname(script))
today <- format(Sys.time(), "%Y-%m-%d", tz = "UTC")
out <- opt("out", file.path(repo, "compat", "lists", today))
n_core <- as.integer(opt("core", "500")); n_bioc <- as.integer(opt("bioc", "50"))
n_shards <- as.integer(opt("shards", "16")); n_core_shards <- as.integer(opt("core-shards", "0")); period <- opt("period", "last-month")
timeout <- opt("timeout", "30"); from <- opt("from", "")
dir.create(file.path(out, "raw"), recursive = TRUE, showWarnings = FALSE)
options(timeout = 600)

# an input: from --from's raw/ when given, else from its URL; kept in raw/
input <- function(name, url, mode = "wb") {
  dest <- file.path(out, "raw", name)
  if (nzchar(from)) {
    src <- file.path(from, "raw", name)
    if (!file.exists(src)) stop("no ", src, call. = FALSE)
    if (normalizePath(src) != normalizePath(dest, mustWork = FALSE)) file.copy(src, dest, overwrite = TRUE)
  } else {
    for (i in 1:3) {
      ok <- tryCatch(utils::download.file(url, dest, mode = mode, quiet = TRUE) == 0, error = function(e) FALSE,
                     warning = function(w) FALSE)
      if (ok) break
      Sys.sleep(5 * i)
    }
    if (!ok) stop("cannot read ", url, call. = FALSE)
  }
  dest
}

# --- CRAN: the packages that need compilation --------------------------------
cran_url <- "https://cloud.r-project.org/web/packages/packages.rds"
db <- as.data.frame(readRDS(input("cran-packages.rds", cran_url)), stringsAsFactors = FALSE)
db <- db[, !duplicated(colnames(db))]
db <- db[!duplicated(db$Package), ]
comp <- db[!is.na(db$NeedsCompilation) & db$NeedsCompilation == "yes", ]
comp <- comp[order(comp$Package), ]

# --- cranlogs: each one's downloads over the period ---------------------------
# The "top" list stops at 100 packages; the totals of named packages do
# not, 400 names a request. The answer is a flat JSON array, read here
# with two patterns (base R has no JSON reader).
batches <- split(comp$Package, ceiling(seq_along(comp$Package) / 400))
dl <- integer(); dates <- character()
for (i in seq_along(batches)) {
  f <- input(sprintf("cranlogs-%02d.json", i),
             paste0("https://cranlogs.r-pkg.org/downloads/total/", period, "/", paste(batches[[i]], collapse = ",")), mode = "w")
  x <- paste(readLines(f, warn = FALSE), collapse = "")
  obj <- regmatches(x, gregexpr("\\{[^{}]*\\}", x))[[1]]
  field <- function(k) sub(paste0(".*\"", k, "\":\"?([^\",}]*)\"?.*"), "\\1", obj)
  d <- suppressWarnings(as.integer(field("downloads"))); names(d) <- field("package")
  dl <- c(dl, d[!is.na(d)])
  dates <- unique(c(dates, paste(field("start"), field("end"))))
}
if (length(dates) != 1) stop("cranlogs answered for more than one period: ", paste(dates, collapse = "; "), call. = FALSE)
comp$downloads <- unname(dl[comp$Package])
unranked <- comp$Package[is.na(comp$downloads)]
comp$downloads[is.na(comp$downloads)] <- 0L
comp <- comp[order(-comp$downloads, comp$Package), ]
comp$rank <- seq_len(nrow(comp))

# --- Bioconductor: software packages that need compilation, by download rank --
# VIEWS of the release that CRAN's R uses (config.yaml's release_version),
# and the download scores of all software packages.
bioc <- data.frame()
if (n_bioc > 0) {
  cfg <- readLines(input("bioc-config.yaml", "https://bioconductor.org/config.yaml", mode = "w"), warn = FALSE)
  rel <- gsub("[^0-9.]", "", sub("^release_version:", "", grep("^release_version:", cfg, value = TRUE)[1]))
  views_url <- sprintf("https://bioconductor.org/packages/%s/bioc/VIEWS", rel)
  v <- as.data.frame(read.dcf(input("bioc-VIEWS", views_url, mode = "w")), stringsAsFactors = FALSE)
  v <- v[!is.na(v$NeedsCompilation) & v$NeedsCompilation == "yes", ]
  sc_url <- "https://bioconductor.org/packages/stats/bioc/bioc_pkg_scores.tab"
  sc <- read.delim(input("bioc-scores.tab", sc_url, mode = "w"), stringsAsFactors = FALSE)
  v$downloads <- sc$Download_score[match(v$Package, sc$Package)]
  v <- v[!is.na(v$downloads), ]
  v <- v[order(-v$downloads, v$Package), ]
  bioc <- utils::head(v, n_bioc)
  bioc$rank <- seq_len(nrow(bioc))
}

# --- the rows -----------------------------------------------------------------
stress_tsv <- file.path(repo, "stress", "packages.tsv")
st <- read.delim(text = grep("^#", readLines(stress_tsv, warn = FALSE), value = TRUE, invert = TRUE),
                 quote = "", comment.char = "", colClasses = "character", na.strings = character())
st <- st[!grepl(":", st$package) & !grepl("(^|[ ,])local($|[ ,@])", st$tags), ]
st <- st[!duplicated(st$package), ]
tier <- function(r) ifelse(r <= 500, "t0500", ifelse(r <= 1000, "t1000", ifelse(r <= 2000, "t2000", "t9999")))
oses <- function(os_type) ifelse(is.na(os_type) | os_type == "", "all", ifelse(os_type == "windows", "windows", "linux,macos"))
needs_rust <- comp$Package[!is.na(comp$SystemRequirements) & grepl("cargo|rustc", comp$SystemRequirements, ignore.case = TRUE)]
row <- function(pkg, group, os_type, note) {
  i <- match(pkg, st$package)
  data.frame(package = pkg, group = group, tags = "-",
             oses = ifelse(is.na(i), oses(os_type), st$oses[i]),
             sysdeps = ifelse(is.na(i), ifelse(pkg %in% needs_rust & group != "bioc", "rust@linux rust@macos", "-"), st$sysdeps[i]),
             env = ifelse(is.na(i), "-", st$env[i]),
             timeout_min = ifelse(is.na(i), timeout, st$timeout_min[i]),
             expect = ifelse(is.na(i), "?", st$expect[i]),
             smoke = ifelse(is.na(i), "TRUE", st$smoke[i]),
             note = ifelse(is.na(i), note, paste0(note, "; the row of stress/packages.tsv")),
             stringsAsFactors = FALSE)
}
cran_rows <- row(comp$Package, tier(comp$rank), comp$OS_type,
                 sprintf("CRAN rank %d of %d compiled, %d downloads", comp$rank, nrow(comp), comp$downloads))
bioc_rows <- if (nrow(bioc)) row(bioc$Package, "bioc", bioc$OS_type,
                                 sprintf("Bioconductor %s rank %d of compiled software, score %s", rel, bioc$rank, bioc$downloads))
header <- function(what) c(
  sprintf("# %s: %s", basename(out), what),
  "# Written by compat/make-list.R (see INPUTS beside this file); the columns are",
  "# those of stress/packages.tsv. Run: STRESS_TSV=<this file> ... stress/stress.R")
write_list <- function(name, what, rows) {
  f <- file.path(out, name)
  writeLines(header(what), f)
  suppressWarnings(write.table(rows, f, append = TRUE, sep = "\t", quote = FALSE, row.names = FALSE))
  nrow(rows)
}
unlink(list.files(out, "^(core|core-[0-9]+|rest-[0-9]+)\\.tsv$", full.names = TRUE))
core <- rbind(cran_rows[comp$rank <= n_core, ], bioc_rows)
n <- c(core.tsv = write_list("core.tsv", sprintf("CRAN compiled ranks 1 to %d and %d Bioconductor packages", n_core, nrow(bioc)), core))
if (n_core_shards > 1) for (s in seq_len(n_core_shards)) {
  name <- sprintf("core-%02d.tsv", s)
  n[name] <- write_list(name, sprintf("core.tsv, shard %d of %d (every %dth row)", s, n_core_shards, n_core_shards),
                        core[seq_len(nrow(core)) %% n_core_shards == s %% n_core_shards, ])
}
rest <- cran_rows[comp$rank > n_core, ]
if (nrow(rest)) for (s in seq_len(n_shards)) {
  name <- sprintf("rest-%02d.tsv", s)
  n[name] <- write_list(name, sprintf("CRAN compiled ranks above %d, shard %d of %d (every %dth rank)", n_core, s, n_shards, n_shards),
                        rest[seq_len(nrow(rest)) %% n_shards == s %% n_shards, ])
}
rank <- rbind(data.frame(source = "CRAN", rank = comp$rank, package = comp$Package, version = comp$Version,
                         downloads = comp$downloads, stringsAsFactors = FALSE),
              if (nrow(bioc)) data.frame(source = paste("Bioconductor", rel), rank = bioc$rank, package = bioc$Package,
                                         version = bioc$Version, downloads = bioc$downloads, stringsAsFactors = FALSE))
write.table(rank, file.path(out, "rank.tsv"), sep = "\t", quote = FALSE, row.names = FALSE)

md5 <- function(f) unname(tools::md5sum(f))
inputs <- sort(list.files(file.path(out, "raw")))
writeLines(c(
  sprintf("written: %s UTC%s", format(Sys.time(), "%Y-%m-%d %H:%M", tz = "UTC"), if (nzchar(from)) paste0(" (from ", from, ")") else ""),
  sprintf("CRAN: %s: %d packages, %d with NeedsCompilation: yes", cran_url, nrow(db), nrow(comp)),
  sprintf("downloads: https://cranlogs.r-pkg.org/downloads/total/%s/<names>, %d requests; period %s", period, length(batches), dates),
  sprintf("SystemRequirements name cargo or rustc (sysdeps rust@linux rust@macos): %d", length(needs_rust)),
  sprintf("no download count (ranked last, 0): %d%s", length(unranked),
          if (length(unranked)) paste0(": ", paste(unranked, collapse = " ")) else ""),
  if (nrow(bioc)) sprintf("Bioconductor %s: %s (NeedsCompilation: yes: %d) and %s (Download_score)", rel, views_url, nrow(v), sc_url),
  sprintf("lists: %s", paste(sprintf("%s %d", names(n), n), collapse = ", ")),
  sprintf("rows taken from stress/packages.tsv: %d", sum(c(comp$Package, bioc$Package) %in% st$package)),
  "inputs (md5):", sprintf("  %s  %s", md5(file.path(out, "raw", inputs)), inputs)),
  file.path(out, "INPUTS"))
message("compat: ", nrow(comp), " CRAN and ", nrow(bioc), " Bioconductor packages; ", length(n), " lists in ", out)
