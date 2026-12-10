# func.R BIN_DIR REF_DIR: binaries built by the prototype R, installed elsewhere and used by the unchanged R
a <- commandArgs(TRUE); lib <- tempfile("lib"); ref <- tempfile("ref"); dir.create(lib); dir.create(ref)
inst <- function(d, l) for (f in list.files(d, "\\.tar\\.gz$", full.names = TRUE)) utils::untar(f, exdir = l)
inst(a[1], lib); inst(a[2], ref)
pk <- list.files(lib); res <- data.frame(package = pk, load = NA, path = NA, sysfile = NA, rdnames = NA, render = NA, rdsame = NA)
.libPaths(c(lib, .libPaths()))
for (i in seq_along(pk)) { p <- pk[i]
  res$load[i] <- tryCatch({ loadNamespace(p, lib.loc = lib); TRUE }, error = function(e) FALSE)
  if (!res$load[i]) next
  res$path[i] <- identical(normalizePath(getNamespaceInfo(p, "path")), normalizePath(file.path(lib, p)))
  res$sysfile[i] <- identical(normalizePath(system.file(package = p)), normalizePath(file.path(lib, p)))
  d1 <- tryCatch(tools::Rd_db(p, lib.loc = lib), error = function(e) NULL); d2 <- tryCatch(tools::Rd_db(p, lib.loc = ref), error = function(e) NULL)
  res$rdnames[i] <- identical(names(d1), names(d2))
  txt <- function(rd) tryCatch(paste(utils::capture.output(tools::Rd2txt(rd, options = list(underline_titles = FALSE))), collapse = "\n"), error = function(e) paste("ERROR", conditionMessage(e)))
  if (length(d1)) { k <- unique(c(1L, length(d1))); t1 <- vapply(d1[k], txt, ""); t2 <- vapply(d2[k], txt, ""); res$render[i] <- !any(grepl("^ERROR", t1)); res$rdsame[i] <- identical(unname(t1), unname(t2)) }
  hf <- tryCatch(utils:::.getHelpFile(as.character(utils::help(names(readRDS(file.path(lib, p, "help", "aliases.rds")))[1], package = (p), lib.loc = lib))), error = function(e) e)
  if (inherits(hf, "error")) res$render[i] <- FALSE
}
for (n in names(res)[-1]) cat(n, ": ", sum(res[[n]] %in% TRUE), " of ", sum(!is.na(res[[n]])), "; not: ", paste(head(res$package[res[[n]] %in% FALSE], 8), collapse = " "), "\n", sep = "")
