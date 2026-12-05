## R's own libcurl and a package's system libcurl in one process, for
## scripts/verify-bundle.sh (b15-release F77, F80, R-D62 D1, R-D63):
##
##   R --vanilla --no-echo -f tls-bind.R --args <rzcurlprobe library> A|B
##
## A: R's internet module first (libcurlVersion(), then a request), then
##    the probe (scripts/rzcurlprobe.c), which loads the system's libcurl
##    as a package linked to it does and makes a request with its own
##    trust. Before linux's private names the probe got the tree's
##    libcurl, whose compiled-in CA file is the build env's (F77).
## B: the probe first, then R's module. Before them R's module bound the
##    system's libcurl (same soname), or, on an OpenSSL 3.0 system, could
##    not load at all: "version OPENSSL_3.2.0 not found" (F80).
## Either order: both requests succeed, the probe's libcurl is not the
## tree's, the tree's libcurl is loaded (linux lib/libcurl.rz.4, macOS
## lib/libcurl.4.dylib), no tree library of an original private name is,
## and R exports no CURL_CA_BUNDLE. Callers read the "TLS-bind: " lines:
## "OK" only when both requests ran; "offline" and "no system libcurl"
## are skips (verify-bundle.sh fails the second in CI).

fail <- function(...) {
  cat("error: ", ..., "\n", sep = "", file = stderr())
  quit(status = 1)
}
args <- commandArgs(TRUE)
if (length(args) != 2L || !args[[2L]] %in% c("A", "B"))
  fail("usage: tls-bind.R <rzcurlprobe library> A|B")
so <- args[[1L]]
order <- args[[2L]]
top <- normalizePath(file.path(R.home(), "..", ".."))
mac <- Sys.info()[["sysname"]] == "Darwin"
syslib <- if (mac) "/usr/lib/libcurl.4.dylib" else "libcurl.so.4"
url <- Sys.getenv("R_ZIG_TLS_CHECK_URL", "https://cloud.r-project.org/")
cert_error <- function(msg)
  grepl("error code (35|58|60|77|83)|certificate|trust anchor|SSL", msg, ignore.case = TRUE)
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
if (!identical(r$res, "ok")) {
  if (cert_error(r$res)) fail("order ", order, ": R's HTTPS request failed verification: ", r$res)
  cat("TLS-bind: offline, requests skipped (", r$res, ")\n", sep = "")
  quit(status = 0)
}
r_ver <- paste0(as.character(r$version), " (", attr(r$version, "ssl_version"), ")")
if (p$rc != 0L)
  fail("order ", order, ": the system's libcurl (", p$version, ", ", p$path, ") failed with code ",
       p$rc, ": ", p$error, " (R's libcurl ", r_ver, " succeeded)")
if (!nzchar(p$path) || in_tree(p$path))
  fail("order ", order, ": the probe's ", syslib, " is the tree's (", p$path, ", ", p$version,
       "): a package linked to the system's libcurl binds R's (F77)")
img <- .Call("rz_images")
tree_img <- img[in_tree(img)]
base <- basename(tree_img)
r_lib <- if (mac) "libcurl.4.dylib" else "libcurl.rz.4"
if (!r_lib %in% base)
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
cat("TLS-bind: order ", order, " OK: R's libcurl ", r_ver, " (<top>/lib/", r_lib, "), the system's ",
    p$version, " (", p$path, "), both HTTPS requests OK, CURL_CA_BUNDLE unset\n", sep = "")
