# compat/cran-checks.R: what CRAN's own check machines say about the
# packages that failed here (compat/README.md). Base R only.
#
# Usage: Rscript compat/cran-checks.R --failures=failures.tsv --checks=DIR --out=FILE
#   --failures=F   failures.tsv of compat/aggregate.R
#   --checks=DIR   check_results.rds and check_details.rds, as downloaded
#                  from https://cran.r-project.org/web/checks/
#   --out=FILE     one row per failing package: its rows of failures.tsv
#                  joined, CRAN's status on four linux flavors, and whether
#                  CRAN's install step fails there too
#
# CRAN's r-devel-linux-x86_64-debian-clang uses the clang and flang that
# r-zig uses (LLVM 23), with the system's libraries installed. A package
# that fails here and installs there fails for a reason of r-zig's own
# (a missing library, zig's linker, the C++ library, the sandbox); one
# that fails to install there too is not r-zig's.

argv <- commandArgs(trailingOnly = TRUE)
opt <- function(name) {
  hit <- grep(paste0("^--", name, "="), argv, value = TRUE)
  if (!length(hit)) stop("missing --", name, call. = FALSE)
  sub(paste0("^--", name, "="), "", hit[[length(hit)]])
}
fail <- read.delim(opt("failures"), quote = "", stringsAsFactors = FALSE, check.names = FALSE)
checks <- opt("checks")
res <- readRDS(file.path(checks, "check_results.rds"))
det <- readRDS(file.path(checks, "check_details.rds"))
flavors <- c(clang = "r-devel-linux-x86_64-debian-clang", fclang = "r-devel-linux-x86_64-fedora-clang",
             gcc = "r-devel-linux-x86_64-debian-gcc", release = "r-release-linux-x86_64")
pk <- unique(fail$package)
out <- data.frame(package = pk, stringsAsFactors = FALSE)
one <- function(col) vapply(pk, function(p) paste(unique(fail[[col]][fail$package == p]), collapse = ","), "")
for (col in intersect(c("leg", "role", "status", "class"), names(fail))) out[[col]] <- one(col)
out$cran_version <- res$Version[match(pk, res$Package)]
out$on_cran <- ifelse(pk %in% res$Package, "yes", "no")
for (n in names(flavors)) {
  r <- res[res$Flavor == flavors[[n]], ]
  out[[n]] <- as.character(r$Status)[match(pk, r$Package)]
}
# the install step: "whether package can be installed" with status ERROR
inst <- det[det$Check == "whether package can be installed" & det$Status == "ERROR" & det$Flavor %in% flavors, ]
out$cran_install_error <- vapply(pk, function(p) {
  f <- inst$Flavor[inst$Package == p]
  paste(names(flavors)[flavors %in% f], collapse = ",")
}, "")
out[is.na(out)] <- ""
write.table(out, opt("out"), sep = "\t", quote = FALSE, row.names = FALSE)
message("cran-checks: ", nrow(out), " packages; on CRAN ", sum(out$on_cran == "yes"),
        "; CRAN's install step fails too for ", sum(nzchar(out$cran_install_error)), "; ", opt("out"))
