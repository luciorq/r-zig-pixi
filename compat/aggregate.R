# compat/aggregate.R: one table from many stress runs (compat/README.md).
# It reads the report.json of every run directory it is given, takes one
# result per package and leg (a leg is an OS, an architecture, a
# distribution and a label), and writes the table package by leg with the
# pass rates and the failures by class. Base R only.
#
# Usage: Rscript compat/aggregate.R --out=DIR [--rank=rank.tsv] [label=]DIR ...
#   DIR         a stress run directory (it holds report.json), or a
#               directory of them (searched for report.json files)
#   label=DIR   a name for that leg's column, when two legs share OS,
#               architecture and distribution (zig=upstream, msys, ...)
#   --rank=F    a rank.tsv of compat/make-list.R: adds rank and downloads,
#               and the rates by rank tier
#   --out=DIR   where table.tsv, table.json, failures.tsv and summary.md go
#
# One result per package and leg: a row where the package was a target
# wins over one where it was a dependency, and a row that installed it
# wins over a "resumed" one (a library carried over from another run).
# Two real results that disagree are both kept in failures.tsv, and the
# worse one counts.

argv <- commandArgs(trailingOnly = TRUE)
opt <- function(name, default = "") {
  hit <- grep(paste0("^--", name, "="), argv, value = TRUE)
  if (length(hit)) sub(paste0("^--", name, "="), "", hit[[length(hit)]]) else default
}
out <- opt("out"); rank_file <- opt("rank")
dirs <- argv[!startsWith(argv, "--")]
if (!nzchar(out) || !length(dirs)) stop("usage: aggregate.R --out=DIR [--rank=rank.tsv] [label=]DIR ...", call. = FALSE)
dir.create(out, recursive = TRUE, showWarnings = FALSE)

# --- a JSON reader for stress.R's reports --------------------------------------
# Objects, arrays, strings, numbers, true, false, null. An object becomes a
# named list, an array a list.
read_json <- function(file) {
  # Line by line: no token crosses a line, and cutting tokens out of one
  # long UTF-8 string takes a time that grows with its square.
  x <- readLines(file, warn = FALSE, encoding = "UTF-8")
  tok <- unlist(regmatches(x, gregexpr("\"(\\\\.|[^\"\\\\])*\"|-?[0-9][0-9.eE+-]*|true|false|null|[][{}:,]", x)), use.names = FALSE)
  i <- 0L
  unq <- function(s) {
    s <- substr(s, 2L, nchar(s) - 1L)
    if (!grepl("\\", s, fixed = TRUE)) return(s)
    s <- gsub("\\\\\\\\", "\001", s)
    s <- gsub("\\\"", "\"", s, fixed = TRUE); s <- gsub("\\n", "\n", s, fixed = TRUE); s <- gsub("\\t", "\t", s, fixed = TRUE)
    s <- gsub("\\/", "/", s, fixed = TRUE)
    gsub("\001", "\\\\", s)
  }
  value <- function() {
    i <<- i + 1L; t <- tok[i]
    c1 <- substr(t, 1L, 1L)
    if (c1 == "{") {
      r <- list()
      if (tok[i + 1L] == "}") { i <<- i + 1L; return(r) }
      repeat {
        i <<- i + 1L; k <- unq(tok[i]); i <<- i + 1L                 # the key, then ':'
        v <- value(); r[k] <- list(v)
        i <<- i + 1L; if (tok[i] == "}") break                        # ',' or '}'
      }
      r
    } else if (c1 == "[") {
      r <- list()
      if (tok[i + 1L] == "]") { i <<- i + 1L; return(r) }
      repeat {
        r[[length(r) + 1L]] <- value()
        i <<- i + 1L; if (tok[i] == "]") break
      }
      r
    } else if (c1 == "\"") unq(t)
    else if (t == "true") TRUE else if (t == "false") FALSE else if (t == "null") NA
    else as.numeric(t)
  }
  value()
}
chr <- function(x) if (is.null(x) || length(x) != 1 || is.na(x)) "" else as.character(x)

# --- the runs ------------------------------------------------------------------
runs <- list()
for (a in dirs) {
  label <- if (grepl("^[A-Za-z0-9_.-]+=", a)) sub("=.*", "", a) else ""
  d <- sub("^[A-Za-z0-9_.-]+=", "", a)
  files <- if (file.exists(file.path(d, "report.json"))) file.path(d, "report.json") else
    list.files(d, "^report\\.json$", recursive = TRUE, full.names = TRUE)
  if (!length(files)) stop("no report.json in ", d, call. = FALSE)
  for (f in sort(files)) runs[[length(runs) + 1L]] <- list(file = f, label = label)
}
rows <- list(); legs <- list()
for (r in runs) {
  j <- read_json(r$file)
  info <- j$info
  leg <- paste(c(chr(info$os), chr(info$arch), chr(info$dist), if (nzchar(r$label)) r$label), collapse = "-")
  res <- j$results
  if (!length(res)) { warning(r$file, ": no results", call. = FALSE); next }
  df <- data.frame(leg = leg,
                   package = vapply(res, function(x) chr(x$package), ""),
                   role = vapply(res, function(x) chr(x$role), ""),
                   group = vapply(res, function(x) chr(x$group), ""),
                   version = vapply(res, function(x) chr(x$version), ""),
                   expect = vapply(res, function(x) chr(x$expect), ""),
                   status = vapply(res, function(x) chr(x$status), ""),
                   class = vapply(res, function(x) chr(x$class), ""),
                   minutes = vapply(res, function(x) if (is.numeric(x$minutes)) x$minutes else NA_real_, 0),
                   first_error = vapply(res, function(x) chr(x$first_error), ""),
                   run = dirname(r$file), stringsAsFactors = FALSE)
  # the machine's directories out of the error lines: the run directory
  # first, as it can be inside the others
  up <- function(x, n) { for (k in seq_len(n)) if (nzchar(x)) x <- dirname(x); if (x %in% c(".", "/")) "" else x }
  for (d in list(c(chr(info$out), "<run>"), c(chr(info$r_home), "<R_HOME>"), c(chr(info$libraries_env), "<env>"),
                 c(up(chr(info$r_home), 2), "<prefix>"), c(up(chr(info$zig_path), 1), "<zig>")))
    if (nzchar(d[1])) df$first_error <- gsub(d[1], d[2], df$first_error, fixed = TRUE)
  rows[[length(rows) + 1L]] <- df
  legs[[length(legs) + 1L]] <- data.frame(
    leg = leg, run = dirname(r$file), date = chr(info$date), r = chr(info$r), commit = chr(info$commit), zig = chr(info$zig),
    builder = chr(info$builder), tsv = basename(chr(info$tsv)), minutes = if (is.numeric(info$minutes)) info$minutes else NA_real_,
    finished = isTRUE(info$finished), error = chr(info$error), rows = nrow(df), stringsAsFactors = FALSE)
}
all <- do.call(rbind, rows); legs <- do.call(rbind, legs)

# --- one result per package and leg ----------------------------------------------
all$real <- all$class != "resumed"
all$bad <- all$status != "ok"
# preference: a target row, then a row that did the install, then the worse result
all <- all[order(all$leg, all$package, all$role != "target", !all$real, !all$bad), ]
key <- paste(all$leg, all$package)
one <- all[!duplicated(key), ]
# real results of one package and leg that disagree
realrows <- all[all$real, ]
dis <- tapply(realrows$status, paste(realrows$leg, realrows$package), function(s) length(unique(s)) > 1)
disagree <- names(dis)[dis]
one$disagree <- paste(one$leg, one$package) %in% disagree

leg_names <- unique(legs$leg)
pk <- sort(unique(one$package))
tab <- data.frame(package = pk, stringsAsFactors = FALSE)
rk <- NULL
if (nzchar(rank_file)) {
  rk <- read.delim(rank_file, stringsAsFactors = FALSE, quote = "")
  rk <- rk[!duplicated(rk$package), ]
  m <- match(pk, rk$package)
  tab$source <- ifelse(is.na(m), "dependency only", rk$source[m]); tab$rank <- rk$rank[m]; tab$downloads <- rk$downloads[m]
}
for (l in leg_names) {
  o <- one[one$leg == l, ]
  m <- match(pk, o$package)
  tab[[l]] <- ifelse(is.na(m), "", ifelse(o$status[m] == "ok", "ok", paste0(o$status[m], ifelse(nzchar(o$class[m]), paste0(" (", o$class[m], ")"), ""))))
}
if (!is.null(rk)) tab <- tab[order(tab$source == "dependency only", tab$source, tab$rank, tab$package), ]
write.table(tab, file.path(out, "table.tsv"), sep = "\t", quote = FALSE, row.names = FALSE, na = "")

fail <- all[all$real & all$bad, c("leg", "package", "role", "group", "version", "status", "class", "expect", "minutes", "first_error", "run")]
fail <- fail[order(fail$leg, fail$class, fail$package), ]
fail$first_error <- gsub("[\t\r\n]+", " ", fail$first_error)
write.table(fail, file.path(out, "failures.tsv"), sep = "\t", quote = FALSE, row.names = FALSE, na = "")

js <- function(x) {
  if (is.data.frame(x)) return(paste0("[", paste(vapply(seq_len(nrow(x)), function(i) js(as.list(x[i, , drop = FALSE])), ""), collapse = ",\n"), "]"))
  if (is.list(x)) return(paste0("{", paste(sprintf("\"%s\":%s", names(x), vapply(x, js, "")), collapse = ","), "}"))
  if (length(x) != 1 || is.na(x)) return("null")
  if (is.logical(x)) return(tolower(x))
  if (is.numeric(x)) return(format(x, scientific = FALSE))
  paste0("\"", gsub("[\001-\037]", " ", gsub("\"", "\\\\\"", gsub("\\\\", "\\\\\\\\", x))), "\"")
}
writeLines(js(list(legs = legs, table = tab)), file.path(out, "table.json"))

# --- summary.md --------------------------------------------------------------------
pct <- function(a, b) if (b) sprintf("%.1f%%", 100 * a / b) else "-"
cell <- function(x) gsub("|", "\\|", x, fixed = TRUE)
md <- c("# r-zig compatibility table", "",
        sprintf("Written %s UTC by compat/aggregate.R from %d report(s). One result per package and leg; `table.tsv` has every row, `failures.tsv` every failure with its first error.",
                format(Sys.time(), "%Y-%m-%d %H:%M", tz = "UTC"), nrow(legs)), "",
        "## Runs", "", "| leg | reports | rows | finished | minutes (sum) | R | zig | commit | lists |", "|---|---|---|---|---|---|---|---|---|")
for (l in leg_names) {
  g <- legs[legs$leg == l, ]
  md <- c(md, sprintf("| %s | %d | %d | %s | %s | %s | %s | %s | %s |", l, nrow(g), sum(g$rows),
                      if (all(g$finished) && !any(nzchar(g$error))) "all" else sprintf("**%d of %d**", sum(g$finished & !nzchar(g$error)), nrow(g)),
                      format(sum(g$minutes, na.rm = TRUE)), paste(unique(g$r), collapse = "; "), paste(unique(g$zig), collapse = "; "),
                      paste(unique(substr(g$commit, 1, 12)), collapse = "; "), paste(unique(g$tsv), collapse = " ")))
}
part <- function(title, sel) {
  o <- one[sel(one), ]
  if (!nrow(o)) return(character())
  x <- c("", paste("##", title), "", "| leg | packages | ok | not ok | pass rate | not ok by class |", "|---|---|---|---|---|---|")
  for (l in leg_names) {
    g <- o[o$leg == l, ]
    if (!nrow(g)) next
    b <- g[g$bad, ]
    cl <- if (nrow(b)) { t <- sort(table(ifelse(nzchar(b$class), b$class, b$status)), decreasing = TRUE); paste(sprintf("%s %d", names(t), t), collapse = ", ") } else ""
    x <- c(x, sprintf("| %s | %d | %d | %d | %s | %s |", l, nrow(g), sum(!g$bad), nrow(b), pct(sum(!g$bad), nrow(g)), cl))
  }
  x
}
md <- c(md, part("Every package installed (targets and dependencies)", function(o) rep(TRUE, nrow(o))))
if (!is.null(rk)) {
  one$source <- rk$source[match(one$package, rk$package)]; one$rank <- rk$rank[match(one$package, rk$package)]
  cran <- function(lo, hi) function(o) !is.na(o$source) & o$source == "CRAN" & o$rank >= lo & o$rank <= hi
  md <- c(md, part("CRAN compiled packages, download ranks 1 to 500", cran(1, 500)),
          part("CRAN compiled packages, ranks 501 to 1000", cran(501, 1000)),
          part("CRAN compiled packages, ranks 1001 to 2000", cran(1001, 2000)),
          part("CRAN compiled packages, ranks above 2000", cran(2001, Inf)),
          part("CRAN compiled packages, all ranks", cran(1, Inf)),
          part("Bioconductor packages of the list", function(o) !is.na(o$source) & grepl("^Bioconductor", o$source)))
  # the share of downloads that the ok packages carry
  tot <- sum(rk$downloads[rk$source == "CRAN"])
  x <- c("", "## Share of CRAN compiled-package downloads that install", "", "| leg | ranked packages run | their share of downloads | share that installs |", "|---|---|---|---|")
  for (l in leg_names) {
    g <- one[one$leg == l & !is.na(one$source) & one$source == "CRAN", ]
    if (!nrow(g)) next
    d <- rk$downloads[match(g$package, rk$package)]
    x <- c(x, sprintf("| %s | %d | %s | %s |", l, nrow(g), pct(sum(d), tot), pct(sum(d[!g$bad]), tot)))
  }
  md <- c(md, x)
}
if (length(leg_names) > 1) {
  # packages whose result differs between legs that both ran them
  w <- tab[, leg_names, drop = FALSE]
  ran <- rowSums(w != "") > 1
  differ <- ran & apply(w, 1, function(v) length(unique(v[v != ""])) > 1)
  md <- c(md, "", "## Packages whose result differs between legs", "",
          sprintf("%d of the %d packages that more than one leg ran.", sum(differ), sum(ran)))
  if (any(differ)) md <- c(md, "", paste0("| package | ", paste(leg_names, collapse = " | "), " |"),
                           paste0("|---|", paste(rep("---", length(leg_names)), collapse = "|"), "|"),
                           apply(cbind(tab$package[differ], w[differ, , drop = FALSE]), 1, function(v) paste0("| ", paste(v, collapse = " | "), " |")))
}
if (length(disagree)) md <- c(md, "", "## One leg, two results", "",
  "A package that two runs of one leg both installed, with different results (the worse one counts):", "", paste0("- ", sort(disagree)))
unfinished <- legs[!legs$finished | nzchar(legs$error), ]
if (nrow(unfinished)) md <- c(md, "", "## Runs that did not finish", "", sprintf("- %s: %s", unfinished$run, ifelse(nzchar(unfinished$error), unfinished$error, "no final report")))
b <- one[one$bad, ]
if (nrow(b)) {
  md <- c(md, "", "## Failures", "", sprintf("%d results; the first 300 by leg and class, all in `failures.tsv`.", nrow(b)), "",
          "| leg | package | role | status | class | first error |", "|---|---|---|---|---|---|")
  b <- b[order(b$leg, b$class, b$package), ]
  b <- utils::head(b, 300)
  md <- c(md, sprintf("| %s | %s | %s | %s | %s | %s |", b$leg, b$package, b$role, b$status, b$class, cell(substr(gsub("[\t\r\n]+", " ", b$first_error), 1, 200))))
}
writeLines(md, file.path(out, "summary.md"))
message("compat: ", nrow(one), " results of ", length(pk), " packages on ", length(leg_names), " leg(s); ", sum(one$bad), " not ok. ", file.path(out, "summary.md"))
