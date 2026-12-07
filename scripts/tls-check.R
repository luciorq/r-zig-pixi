## TLS trust check for the standalone tree and the wheel, shared by
## scripts/verify-bundle.sh and scripts/wheel-test.sh. Run it with
## `Rscript --vanilla` in an emptied environment (`env -i`).
##
## The vendored libcurl/OpenSSL carry the build env's CA paths compiled
## in. The tree ships ssl/cacert.pem (beside lib/R, conda's place) and
## sets R_ZIG_CA_BUNDLE in etc/Renviron (a conda env: ca-certificates'
## file there); R's libcurl.c (zigbuild/patches, 0011-libcurl-ca-bundle)
## picks CURL_CA_BUNDLE, else SSL_CERT_FILE, else SSL_CERT_DIR, else that
## file, else the system bundle (b16 T9, B16-D50: R's environment first),
## and exports nothing: only R's module uses that libcurl (linux: private
## sonames; b15-release F77, F80, R-D63). Callers read the "TLS: " lines:
## "requests OK" is printed only when HTTPS requests really ran, so an
## offline machine is reported as a skip, never as a pass. Each step opens
## /r-zig-tls-mark/<step> (it does not exist) first, so a caller's strace
## of the run can tell the steps' files apart (verify-bundle.sh).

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
mark <- function(step) invisible(suppressWarnings(tryCatch(close(file(file.path("/r-zig-tls-mark", step), "r")), error = function(e) NULL)))

## 0. The internet module loaded with no request (libcurlVersion(), as
##    the help server, a socket or a PSOCK cluster load it).
invisible(libcurlVersion())
no_export("once the internet module is loaded")

## 1. Default trust: R's environment's bundle (R_ZIG_CA_BUNDLE), before
##    the system's (a caller's strace shows the file).
mark("1")
res <- head_url()
no_export("after a request")
if (!identical(res, "ok")) {
  if (cert_error(res)) fail("HTTPS certificate verification failed: ", res)
  cat("TLS: offline, requests skipped (", res, ")\n", sep = "")
  quit(status = 0)
}

## 1b. R_ZIG_CA_BUNDLE naming no file: the system bundle, read per
##     request (no restart); with none on this machine, a certificate error.
sys_ca <- c("/etc/ssl/certs/ca-certificates.crt", "/etc/pki/tls/certs/ca-bundle.crt", "/etc/ssl/ca-bundle.pem",
            "/etc/pki/ca-trust/extracted/pem/tls-ca-bundle.pem", "/etc/ssl/cert.pem")
sys_ca <- sys_ca[file.access(sys_ca, 4L) == 0L]
mark("1b")
Sys.setenv(R_ZIG_CA_BUNDLE = file.path(tempdir(), "no-such-bundle.pem"))
res <- head_url()
Sys.setenv(R_ZIG_CA_BUNDLE = ca)
if (length(sys_ca)) {
  if (!identical(res, "ok")) fail("HTTPS with R_ZIG_CA_BUNDLE missing (system bundle ", sys_ca[1L], ") failed: ", res)
} else if (identical(res, "ok") || !cert_error(res)) {
  fail("R_ZIG_CA_BUNDLE missing and no system bundle, yet not a certificate error: ", res)
}

## 1c. SSL_CERT_DIR (when SSL_CERT_FILE is unset): curl's CA directory and
##     no CA file, so an empty directory must fail; a hashed system
##     directory (Debian's /etc/ssl/certs) must verify.
mark("1c")
empty_dir <- file.path(tempdir(), "no-certs"); dir.create(empty_dir, showWarnings = FALSE)
Sys.setenv(SSL_CERT_DIR = empty_dir)
res <- head_url()
if (identical(res, "ok")) fail("R ignored SSL_CERT_DIR (an empty directory verified)")
if (!cert_error(res)) fail("unexpected error with an empty SSL_CERT_DIR: ", res)
hashed <- "/etc/ssl/certs"
if (length(list.files(hashed, "^[0-9a-f]{8}[.][0-9]$"))) {
  Sys.setenv(SSL_CERT_DIR = hashed)
  res <- head_url()
  if (!identical(res, "ok")) fail("HTTPS with SSL_CERT_DIR=", hashed, " failed: ", res)
}
Sys.unsetenv("SSL_CERT_DIR")

## 2. The shipped bundle itself, through SSL_CERT_FILE.
mark("2")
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

mark("end")
cat("TLS: requests OK (default trust, R_ZIG_CA_BUNDLE missing -> system, SSL_CERT_DIR, shipped bundle, CA rule active, CURL_CA_BUNDLE never exported, the user's honoured; bundle ",
    sub(top, "<top>", normalizePath(ca), fixed = TRUE), ")\n", sep = "")
