## prototype (feat-just-works P54): R's two path records made path-free.
## Appended to a COPY of R's library/base/R/Rprofile; active when RZ_PROTO is set.
local({
  if (!nzchar(Sys.getenv("RZ_PROTO"))) return(invisible())
  ns <- asNamespace("tools")
  put <- function(name, f) { environment(f) <- ns; unlockBinding(name, ns); assign(name, f, envir = ns); lockBinding(name, ns) }
  ## 1. R/<pkg>.rdb: the namespace's saved path is the package's name, not <library>/<pkg>
  orig <- get("makeLazyLoading", ns)
  put("makeLazyLoading", eval(bquote(function(package, lib.loc = NULL, compress = TRUE,
        keep.source = getOption("keep.source.pkgs"), keep.parse.data = getOption("keep.parse.data.pkgs"),
        set.install.dir = NULL)
    .(orig)(package, lib.loc, compress, keep.source, keep.parse.data, set.install.dir = package))))
  ## 2. the help database: file names relative to the package's source
  origRd <- get(".install_package_Rd_objects", ns)
  b <- deparse(body(origRd))
  i <- grep("dir <- file_path_as_absolute(dir)", b, fixed = TRUE); stopifnot(length(i) == 1L)
  b[i] <- "owd <- setwd(dir); on.exit(setwd(owd)); dir <- '.'"
  j <- grep("makeLazyLoadDB(db,", b, fixed = TRUE); stopifnot(length(j) == 1L)
  fix <- "local({ walk <- function(x) { s <- attr(x, 'srcref'); if (!is.null(s)) { sf <- attr(s, 'srcfile'); if (is.environment(sf)) sf$wd <- '.' }; if (is.list(x)) for (e in x) walk(e) }; for (rd in db) walk(rd) });"
  b[j] <- paste(fix, b[j])
  f <- origRd; body(f) <- parse(text = b)[[1L]]
  put(".install_package_Rd_objects", f)
})
## 3. srcfilecopy(): the time of a source that is not a file is SOURCE_DATE_EPOCH when that is set
local({
  if (!nzchar(Sys.getenv("RZ_PROTO"))) return(invisible())
  for (e in list(baseenv(), .BaseNamespaceEnv)) {
    f <- get("srcfilecopy", e)
    formals(f)$timestamp <- quote(if (nzchar(Sys.getenv("SOURCE_DATE_EPOCH"))) .POSIXct(as.numeric(Sys.getenv("SOURCE_DATE_EPOCH"))) else Sys.time())
    unlockBinding("srcfilecopy", e); assign("srcfilecopy", f, envir = e); lockBinding("srcfilecopy", e)
  }
})
