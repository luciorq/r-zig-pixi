# compat/causes.R: what each cause of failure costs (compat/README.md).
# Base R only.
#
# Usage: Rscript compat/causes.R --dir=DIR [--causes=FILE]
#   --dir=DIR      a directory of compat/aggregate.R: its failures.tsv and
#                  table.tsv are read; roots.tsv and causes.md are written
#   --causes=FILE  the causes read by hand: package, leg, cause, detail
#                  (default DIR/causes.tsv)
#
# A root is a package that failed itself; a package that was skipped names
# the roots below it in its first error ("failed dependency: ..."). For
# every leg and cause: the roots, the packages it blocks (a root of this
# cause is among theirs) and the packages it alone blocks (all their
# roots have this cause: what repairing it gains). A root with no row in
# the causes file is listed as "unread", and the script fails.

argv <- commandArgs(trailingOnly = TRUE)
opt <- function(name, default = "") {
  hit <- grep(paste0("^--", name, "="), argv, value = TRUE)
  if (length(hit)) sub(paste0("^--", name, "="), "", hit[[length(hit)]]) else default
}
dir <- opt("dir"); if (!nzchar(dir)) stop("usage: causes.R --dir=DIR [--causes=FILE]", call. = FALSE)
rd <- function(f, ...) read.delim(f, quote = "", stringsAsFactors = FALSE, check.names = FALSE, na.strings = character(), ...)
fail <- rd(file.path(dir, "failures.tsv"))
tab <- rd(file.path(dir, "table.tsv"))
cl <- readLines(opt("causes", file.path(dir, "causes.tsv")), warn = FALSE, encoding = "UTF-8")
causes <- rd(text = cl[!startsWith(cl, "#")], colClasses = "character") # a detail may have a # in it; a leg column
causes$leg[is.na(causes$leg)] <- ""                              # with no entry at all stays text
total <- sum(as.numeric(tab$downloads[tab$source == "CRAN"]), na.rm = TRUE)
dl <- function(p) sum(as.numeric(tab$downloads[tab$package %in% p & tab$source == "CRAN"]), na.rm = TRUE)
cause_of <- function(p, leg) {
  r <- causes[causes$package == p & (causes$leg == "" | startsWith(leg, causes$leg)), ]
  if (nrow(r)) r$cause[[1]] else "unread"
}
roots <- NULL; lines <- c("# Causes of failure", "",
  "Written by compat/causes.R from `failures.tsv` and `causes.tsv`. blocks: packages that failed or were skipped with a root of this cause below them; alone: those with no root of another cause, which repairing this cause gains. Downloads: the share of CRAN's compiled-package downloads of the list.", "")
for (leg in unique(fail$leg)) {
  f <- fail[fail$leg == leg, ]
  dep <- f$status == "skipped"
  own <- unique(f$package[!dep])                                 # the roots
  rc <- vapply(own, cause_of, "", leg = leg)
  # every not-ok package and the roots below it
  below <- lapply(split(f, f$package), function(x) {
    if (any(x$status != "skipped")) return(x$package[[1]])
    intersect(unique(unlist(strsplit(sub("^failed dependency: *", "", x$first_error), " +"))), own)
  })
  for (r in own) {
    hit <- names(below)[vapply(below, function(b) r %in% b, NA)]
    roots <- rbind(roots, data.frame(leg = leg, package = r, cause = rc[[r]], blocks = length(hit),
      detail = paste(causes$detail[causes$package == r & (causes$leg == "" | startsWith(leg, causes$leg))][1]),
      blocked = paste(setdiff(hit, r), collapse = " "), stringsAsFactors = FALSE))
  }
  lines <- c(lines, paste0("## ", leg), "", "| cause | roots | blocks | alone | downloads lost alone |", "|---|---|---|---|---|")
  for (ca in names(sort(table(rc), decreasing = TRUE))) {
    mine <- names(rc)[rc == ca]
    any_ <- names(below)[vapply(below, function(b) any(b %in% mine), NA)]
    all_ <- names(below)[vapply(below, function(b) length(b) > 0 && all(b %in% mine), NA)]
    lines <- c(lines, sprintf("| %s | %d | %d | %d | %.2f%% |", ca, length(mine), length(any_), length(all_), 100 * dl(all_) / total))
  }
  lost <- names(below)[!vapply(below, length, 0L)]
  if (length(lost)) lines <- c(lines, "", paste0("Skipped with no failed root in this leg: ", paste(lost, collapse = " ")))
  lines <- c(lines, "")
}
roots <- roots[order(roots$leg, roots$cause, -roots$blocks, roots$package), ]
write.table(roots, file.path(dir, "roots.tsv"), sep = "\t", quote = FALSE, row.names = FALSE)
writeLines(lines, file.path(dir, "causes.md"))
unread <- roots$package[roots$cause == "unread"]
message("causes: ", nrow(roots), " roots in ", length(unique(roots$leg)), " leg(s); ", file.path(dir, "causes.md"))
if (length(unread)) stop("no cause for: ", paste(unique(unread), collapse = " "), call. = FALSE)
