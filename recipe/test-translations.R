## r-zig-translations' test (recipe.yaml): with R's message catalogs
## installed (library/translations), R's own messages are translated
## (runtime-capabilities RC-D4, RC-F14). Run with Rscript.
stopifnot(capabilities("NLS"))
d <- system.file(package = "translations")
if (!nzchar(d)) stop("no translations package")
stopifnot(file.exists(file.path(d, "de", "LC_MESSAGES", "R.mo")),
          file.exists(file.path(d, "pt_BR", "LC_MESSAGES", "R-base.mo")))
## The language is taken when the session starts, so a child R is asked.
## gettext ignores LANGUAGE in the C locale, and glibc's in C.UTF-8 too,
## so on unix the child needs a UTF-8 locale of another name that the
## machine has (locale -a): en_US's, else the first there is. Windows
## and macOS have en_US.UTF-8; the machine's own locale is tried last
## (rattler-build's test sets LANG=C.UTF-8, which Windows refuses).
locales <- "en_US.UTF-8"
if (.Platform$OS.type == "unix") {
  have <- tryCatch(system2("locale", "-a", stdout = TRUE, stderr = FALSE), error = function(e) character(), warning = function(w) character())
  utf8 <- grep("^[a-z][a-z]_[A-Z][A-Z][.]utf-?8$", have, ignore.case = TRUE, value = TRUE)
  locales <- unique(c(grep("^en_US", utf8, value = TRUE), utf8, locales))[1L]
}
ask <- function(lang) {
  rs <- file.path(R.home("bin"), "Rscript")
  code <- shQuote("cat(tryCatch(log(-1), warning = conditionMessage))")
  got <- ""
  ## The child's environment is this session's, set here and put back:
  ## system2's env= is a prefix of a shell command on unix, and on
  ## Windows arguments R takes and Rscript reads as its script's name.
  vars <- c("LANGUAGE", "LC_ALL", "LANG")
  old <- Sys.getenv(vars, unset = NA)
  on.exit({
    Sys.unsetenv(vars[is.na(old)])
    if (any(!is.na(old))) do.call(Sys.setenv, as.list(old[!is.na(old)]))
  })
  for (loc in c(locales, "")) {
    Sys.setenv(LANGUAGE = lang)
    if (nzchar(loc)) Sys.setenv(LC_ALL = loc) else Sys.unsetenv(c("LC_ALL", "LANG"))
    out <- suppressWarnings(system2(rs, c("--vanilla", "-e", code), stdout = TRUE, stderr = FALSE))
    got <- paste(out, collapse = "\n")
    if (nzchar(got) && !identical(got, "NaNs produced")) break
  }
  got
}
en <- ask("en")
if (!identical(en, "NaNs produced")) stop("LANGUAGE=en: '", en, "'")
for (lang in c("de", "fr", "pt_BR", "ja")) {
  msg <- ask(lang)
  if (!nzchar(msg) || identical(msg, en))
    stop("LANGUAGE=", lang, ": the message is not translated ('", msg, "'; tried the locale ", locales,
         " and the machine's own: on linux this needs a UTF-8 locale other than C.UTF-8, see locale -a)")
  cat("LANGUAGE=", lang, ": ", msg, "\n", sep = "")
}
cat("conda translations OK\n")
