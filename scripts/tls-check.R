## TLS trust check for the standalone tree and the wheel, shared by
## scripts/verify-bundle.sh and scripts/wheel-test.sh. Run it with
## `Rscript --vanilla` in an emptied environment (`env -i`).
##
## The vendored libcurl/OpenSSL carry the build env's CA paths compiled
## in. The tree ships ssl/cacert.pem (beside lib/R, conda's place) and
## sets R_ZIG_CA_BUNDLE in etc/Renviron; R's libcurl.c (zigbuild/patches,
## 0011-libcurl-ca-bundle) picks CURL_CA_BUNDLE, else SSL_CERT_FILE, else
## the system bundle, else the shipped file, and exports nothing: only R's
## module uses that libcurl (linux: private sonames; b15-release F77, F80,
## R-D63). Callers read the "TLS: " lines: "requests OK" is printed
## only when HTTPS requests really ran, so an offline machine is reported
## as a skip, never as a pass.

fail <- function(...) {
  cat("error: ", ..., "\n", sep = "", file = stderr())
  quit(status = 1)
}

## The tree's top: R_HOME is <top>/lib/R.
top <- normalizePath(file.path(R.home(), "..", ".."))

## R must not export CURL_CA_BUNDLE: every program R starts (curl,
## Python's requests, ...) would drop its own trust for the shipped copy.
## Checked at start, once the internet module is loaded and after
## requests (b15-release R-D63: nothing is exported, at any time).
no_export <- function(when)
  if (nzchar(Sys.getenv("CURL_CA_BUNDLE")))
    fail("CURL_CA_BUNDLE is set in R's environment ", when, " (", Sys.getenv("CURL_CA_BUNDLE"),
         "); only R_ZIG_CA_BUNDLE should be")
no_export("at start")

ca <- Sys.getenv("R_ZIG_CA_BUNDLE")
if (!nzchar(ca) || !file.exists(ca) ||
    !identical(normalizePath(ca), file.path(top, "ssl", "cacert.pem")))
  fail("R_ZIG_CA_BUNDLE is not the tree's ssl/cacert.pem: '", ca, "'")
if (!any(grepl("BEGIN CERTIFICATE", readLines(ca, warn = FALSE), fixed = TRUE)))
  fail("R_ZIG_CA_BUNDLE has no certificates: ", ca)

## Overridable to exercise the offline branch (an unresolvable host).
url <- Sys.getenv("R_ZIG_TLS_CHECK_URL", "https://cloud.r-project.org/")
head_url <- function() tryCatch({
  curlGetHeaders(url, timeout = 20L)
  "ok"
}, error = function(e) trimws(gsub("\\s+", " ", conditionMessage(e))))
cert_error <- function(msg)
  grepl("error code (35|58|60|77|83)|certificate|trust anchor|SSL", msg, ignore.case = TRUE)

## 0. The internet module loaded with no request (libcurlVersion(), as
##    the help server, a socket or a PSOCK cluster load it).
invisible(libcurlVersion())
no_export("once the internet module is loaded")

## 1. Default trust: the system bundle, or the shipped one where there is
##    none.
res <- head_url()
no_export("after a request")
if (!identical(res, "ok")) {
  if (cert_error(res)) fail("HTTPS certificate verification failed: ", res)
  cat("TLS: offline, requests skipped (", res, ")\n", sep = "")
  quit(status = 0)
}

## 2. The shipped bundle itself, through SSL_CERT_FILE.
Sys.setenv(SSL_CERT_FILE = ca)
res <- head_url()
if (!identical(res, "ok")) fail("HTTPS with the shipped bundle failed: ", res)

## 3. The CA rule is compiled in: an SSL_CERT_FILE without certificates
##    must make verification fail. An unpatched libcurl.c ignores it and
##    silently uses the compiled-in (build machine's) path.
empty <- tempfile(fileext = ".pem")
invisible(file.create(empty))
Sys.setenv(SSL_CERT_FILE = empty)
res <- head_url()
if (identical(res, "ok"))
  fail("R ignored SSL_CERT_FILE: the libcurl.c CA patch is not in this build")
if (!cert_error(res)) fail("unexpected error with an empty SSL_CERT_FILE: ", res)
Sys.unsetenv("SSL_CERT_FILE")
no_export("after the SSL_CERT_FILE requests")

## 4. A user's own CURL_CA_BUNDLE wins and stays: the empty file again,
##    now through CURL_CA_BUNDLE, must fail, and the variable keep its
##    value; unset again, requests work and it stays unset.
user_ca <- tempfile(fileext = ".pem"); invisible(file.create(user_ca))
Sys.setenv(CURL_CA_BUNDLE = user_ca)
res <- head_url()
if (identical(res, "ok")) fail("R ignored the user's CURL_CA_BUNDLE")
if (!cert_error(res)) fail("unexpected error with the user's empty CURL_CA_BUNDLE: ", res)
if (!identical(Sys.getenv("CURL_CA_BUNDLE"), user_ca))
  fail("the user's CURL_CA_BUNDLE was changed to '", Sys.getenv("CURL_CA_BUNDLE"), "'")
Sys.unsetenv("CURL_CA_BUNDLE")
res <- head_url()
if (!identical(res, "ok")) fail("HTTPS after unsetting CURL_CA_BUNDLE failed: ", res)
no_export("after unsetting the user's CURL_CA_BUNDLE")

cat("TLS: requests OK (default trust, shipped bundle, CA rule active, CURL_CA_BUNDLE never exported, the user's honoured; bundle ",
    sub(top, "<top>", normalizePath(ca), fixed = TRUE), ")\n", sep = "")
