# compat/libs.R: the system libraries the packages of a run use, ranked:
# the demand list for static zig-* libraries (compat/README.md). Base R.
#
# Usage: Rscript compat/libs.R --needed=FILE --rank=rank.tsv --out=FILE
#   --needed=FILE  the output of compat/needed.sh for a run
#   --rank=FILE    rank.tsv of the run's lists (package, rank, downloads)
#   --out=FILE     libraries.tsv: library, packages, share (of the
#                  downloads of ranked compiled CRAN packages), first (the
#                  five most-downloaded packages that use it)
# A library is a NEEDED name without "lib", ".so" and the version. R's own
# libraries, the C, C++ and Fortran runtimes and OpenMP are left out: R
# ships them. A package counts once per library, whatever list it was
# built in (a seeded list holds copies of core's packages).
argv <- commandArgs(trailingOnly = TRUE)
opt <- function(name) {
  hit <- grep(paste0("^--", name, "="), argv, value = TRUE)
  if (!length(hit)) stop("usage: libs.R --needed=FILE --rank=rank.tsv --out=FILE", call. = FALSE)
  sub(paste0("^--", name, "="), "", hit[[length(hit)]])
}
need <- read.delim(opt("needed"), header = FALSE, col.names = c("list", "package", "needed"), quote = "", stringsAsFactors = FALSE)
rank <- read.delim(opt("rank"), comment.char = "#", quote = "", stringsAsFactors = FALSE)
path <- grepl("/", need$needed, fixed = TRUE)                   # another package's library, linked by its path
if (any(path)) message("libs: ", sum(path), " NEEDED entries are paths, left out: ", paste(unique(need$package[path]), collapse = " "))
need <- need[!path, ]
need$library <- sub("\\.so.*$", "", sub("^lib", "", need$needed))
own <- c("R", "Rblas", "Rlapack", "c", "m", "pthread", "dl", "rt", "resolv", "util", "stdc++", "gcc_s", "omp", "gomp",
         "flang_rt.runtime", "FortranRuntime", "FortranDecimal", "quadmath", "atomic", "c++", "c++abi", "unwind")
need <- need[!need$library %in% own & !grepl("^ld-linux", need$needed), ]
need <- unique(need[c("package", "library")])
cran <- rank[rank$source == "CRAN", ]
total <- sum(cran$downloads)
need$rank <- cran$rank[match(need$package, cran$package)]
need$downloads <- cran$downloads[match(need$package, cran$package)]
rows <- lapply(split(need, need$library), function(d) {
  d <- d[order(d$rank, d$package, na.last = TRUE), ]
  data.frame(library = d$library[1], packages = nrow(d),
             share = sprintf("%.2f%%", 100 * sum(d$downloads, na.rm = TRUE) / total),
             downloads = sum(d$downloads, na.rm = TRUE),
             first = paste(head(d$package, 5), collapse = " "), stringsAsFactors = FALSE)
})
out <- do.call(rbind, rows)
out <- out[order(-out$packages, -out$downloads, out$library), ]
write.table(out[c("library", "packages", "share", "first")], opt("out"), sep = "\t", quote = FALSE, row.names = FALSE)
message("libs: ", nrow(out), " libraries used by ", length(unique(need$package)), " packages; ", opt("out"))
