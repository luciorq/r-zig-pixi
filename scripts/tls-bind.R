## R's own libcurl and a package's system libcurl in one process, for
## scripts/verify-bundle.sh (b15-release F77, F80, R-D62 D1, R-D63):
##
##   R --vanilla --no-echo -f tls-bind.R --args <rzcurlprobe library> A|B ["<version> OpenSSL/<version>"]
##
## The third argument (one R, wave 17): R's libcurl is zig-libcurl's
## archive inside internet.so, so no tree libcurl image is loaded at all
## (that is checked instead of the image's name), and libcurlVersion()
## must report the given libcurl version and OpenSSL, the tree's records'
## zig-libcurl and zig-openssl (verify-bundle.sh also checks that neither
## internet.so nor libR needs a libcurl).
##
## A: R's internet module first (libcurlVersion(), then a request), then
##    the probe (scripts/rzcurlprobe.c), which loads the system's libcurl
##    as a package linked to it does and makes a request with its own
##    trust. Before linux's private names the probe got the tree's
##    libcurl, whose compiled-in CA file is the build env's (F77).
## B: the probe first, then R's module. Before them R's module bound the
##    system's libcurl (same soname), or, on an OpenSSL 3.0 system, could
##    not load at all: "version OPENSSL_3.2.0 not found" (F80).
## Either order: the probe's libcurl is not the tree's, the tree's
## libcurl is loaded (linux lib/libcurl.rz.4, macOS lib/libcurl.4.dylib;
## one R: inside internet.so, see the third argument),
## no tree library of an original private name is, R exports no
## CURL_CA_BUNDLE (all checked offline too), and both requests succeed.
## A certificate error of either request fails; any other error of one
## (a name not resolved, a timeout) is the network's, and makes the
## order a skip (b15-release F82). Callers read the "TLS-bind: " lines:
## "OK" only when both requests ran; "offline" and "no system libcurl"
## are skips (verify-bundle.sh fails the second in CI).

fail <- function(...) {
  cat("error: ", ..., "\n", sep = "", file = stderr())
  quit(status = 1)
}
args <- commandArgs(TRUE)
if (!length(args) %in% c(2L, 3L) || !args[[2L]] %in% c("A", "B"))
  fail("usage: tls-bind.R <rzcurlprobe library> A|B [\"<version> OpenSSL/<version>\"]")
so <- args[[1L]]
order <- args[[2L]]
static <- if (length(args) == 3L) args[[3L]] else ""
top <- normalizePath(file.path(R.home(), "..", ".."))
mac <- Sys.info()[["sysname"]] == "Darwin"
syslib <- if (mac) "/usr/lib/libcurl.4.dylib" else "libcurl.so.4"
url <- Sys.getenv("R_ZIG_TLS_CHECK_URL", "https://cloud.r-project.org/")
cert_error <- function(msg)
  grepl("error code (35|58|60|77|83)|certificate|trust anchor|SSL", msg, ignore.case = TRUE)
## the probe's libcurl codes of a TLS or certificate failure
cert_code <- function(rc) rc %in% c(35L, 58L, 60L, 77L, 83L)
in_tree <- function(p) startsWith(normalizePath(p, mustWork = FALSE), paste0(top, "/"))

dyn.load(so)
probe <- function() .Call("rz_probe", syslib, url)
r_side <- function() {
  v <- tryCatch(libcurlVersion(), error = function(e)
    fail("order ", order, ": R's internet module did not load: ", conditionMessage(e)))
  if (nzchar(Sys.getenv("CURL_CA_BUNDLE")))
    fail("order ", order, ": CURL_CA_BUNDLE is set once the internet module is loaded (",
         Sys.getenv("CURL_CA_BUNDLE"), "); R exports nothing")
  res <- tryCatch({
    curlGetHeaders(url, timeout = 20L)
    "ok"
  }, error = function(e) trimws(gsub("\\s+", " ", conditionMessage(e))))
  list(version = v, res = res)
}

if (order == "A") {
  r <- r_side()
  p <- probe()
} else {
  p <- probe()
  r <- r_side()
}
if (p$rc == -1L) {
  cat("TLS-bind: no system libcurl (", syslib, ": ", p$error, ")\n", sep = "")
  quit(status = 0)
}
if (p$rc == -2L)
  fail("order ", order, ": the system's libcurl (", syslib, ") cannot be used: ", p$error)
if (!nzchar(p$path) || in_tree(p$path))
  fail("order ", order, ": the probe's ", syslib, " is the tree's (", p$path, ", ", p$version,
       "): a package linked to the system's libcurl binds R's (F77)")
img <- .Call("rz_images")
tree_img <- img[in_tree(img)]
base <- basename(tree_img)
r_lib <- if (mac) "libcurl.4.dylib" else "libcurl.rz.4"
if (nzchar(static)) {
  ## one R: zig-libcurl inside internet.so, so R's own is the version the
  ## tree's records name, and no tree libcurl image is loaded at all
  r_lib <- "modules/internet.so"
  got <- paste(as.character(r$version), attr(r$version, "ssl_version"))
  if (!identical(got, static))
    fail("order ", order, ": R's libcurlVersion() is ", got, ", not zig-libcurl's ", static,
         " (the tree's records): R's internet module bound another libcurl (F80)")
  cimg <- grep("^libcurl[.]", base, value = TRUE)
  if (length(cimg))
    fail("order ", order, ": a tree libcurl image is loaded (", paste(cimg, collapse = " "),
         "), though R's libcurl is inside internet.so")
  if (!"internet.so" %in% base)
    fail("order ", order, ": R's internet module is not among the tree's images: ", paste(base, collapse = " "))
} else if (!r_lib %in% base)
  fail("order ", order, ": no tree ", r_lib, " is loaded: R's module bound another libcurl (F80); the tree's images: ",
       paste(base, collapse = " "))
if (!mac) {
  orig <- grep("^lib(curl|ssl|crypto|fontconfig)\\.so\\.", base, value = TRUE)
  if (length(orig))
    fail("order ", order, ": tree libraries loaded by their original names: ", paste(orig, collapse = " "))
}
if (!any(normalizePath(img, mustWork = FALSE) == normalizePath(p$path, mustWork = FALSE)))
  fail("order ", order, ": the probe's libcurl ", p$path, " is not in the process's image list")
if (nzchar(Sys.getenv("CURL_CA_BUNDLE")))
  fail("order ", order, ": CURL_CA_BUNDLE is set after the requests (", Sys.getenv("CURL_CA_BUNDLE"), ")")
r_ver <- paste0(as.character(r$version), " (", attr(r$version, "ssl_version"), ")")
if (!identical(r$res, "ok") && cert_error(r$res))
  fail("order ", order, ": R's HTTPS request failed verification: ", r$res)
if (p$rc != 0L && (cert_code(p$rc) || cert_error(p$error)))
  fail("order ", order, ": the system's libcurl (", p$version, ", ", p$path, ") failed verification with code ",
       p$rc, ": ", p$error, " (R's libcurl ", r_ver, ": ", r$res, ")")
if (!identical(r$res, "ok") || p$rc != 0L) {
  cat("TLS-bind: order ", order, " offline, requests skipped (R's libcurl: ", r$res, "; the system's: ",
      if (p$rc == 0L) "ok" else paste0("code ", p$rc, ": ", p$error), "); the libraries each bound checked\n", sep = "")
  quit(status = 0)
}
cat("TLS-bind: order ", order, " OK: R's libcurl ", r_ver, " (<top>/", if (nzchar(static)) "lib/R/" else "lib/", r_lib, "), the system's ",
    p$version, " (", p$path, "), both HTTPS requests OK, CURL_CA_BUNDLE unset\n", sep = "")
