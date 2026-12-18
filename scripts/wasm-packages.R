# The 22 packages' answers (wave 19 stage 11, .github/devdocs/w19-wasm/PLAN.md;
# the feat-wasm lane's W-F15 list): run by the native R on the native
# library and by the wasm R on the target library that `rzig cross-install`
# built, by scripts/wasm-test.sh, which compares the two outputs line by
# line. Each package's line is "<package>\t<answer>", or "<package>\tERROR
# <message>"; nothing in an answer depends on the platform, the time, the
# terminal or a random draw, so the two outputs must be the same.
#
#   Rscript wasm-packages.R <library>
lib <- commandArgs(TRUE)[1]
.libPaths(c(lib, .libPaths()))
# no colour and ASCII output from cli (pillar, tibble): whether a terminal
# has them is the platform's, not the package's
options(width = 80, digits = 7, warn = 1, cli.num_colors = 1, cli.unicode = FALSE, crayon.enabled = FALSE)
Sys.setenv(TZ = "UTC")

answers <- list(
  R6 = function() {
    C <- R6::R6Class("C", public = list(n = 0, add = function() { self$n <- self$n + 1; invisible(self) }))
    C$new()$add()$add()$n
  },
  magrittr = function() { `%>%` <- magrittr::`%>%`; c(1, 4, 9) %>% sqrt() %>% sum() },
  glue = function() as.character(glue::glue("x={1 + 1}, y={toupper('a')}")),
  cli = function() cli::pluralize("{2} file{?s}, {1} dir{?s}"),
  rlang = function() c(rlang::hash(list(a = 1, b = "x")), class(rlang::catch_cnd(rlang::abort("e", class = "my_error")))[1]),
  jsonlite = function() as.character(jsonlite::toJSON(list(a = 1:3, b = "x", c = TRUE), auto_unbox = TRUE)),
  digest = function() c(digest::digest("abc", algo = "sha256", serialize = FALSE), digest::digest("abc", algo = "crc32", serialize = FALSE)),
  fansi = function() c(fansi::strip_sgr("\033[31mred\033[0m"), fansi::nchar_ctl("\033[1mbold\033[0m")),
  utf8 = function() c(utf8::utf8_width("日本語"), utf8::utf8_normalize("é") == "é"),
  data.table = function() {
    dt <- data.table::data.table(g = c(1, 1, 2, 2, 2), v = 1:5)
    r <- dt[, list(s = sum(v), n = .N), by = g]
    c(r$s, r$n, data.table::fread(text = "a,b\n1,x\n2,y")$b)
  },
  # Rcpp's own registered C++ routines (evalCpp and friends compile, and
  # the wasm R has no compiler)
  Rcpp = function() { loadNamespace("Rcpp"); c(.Call("getRcppVersionStrings", PACKAGE = "Rcpp"), .Call("rcpp_can_use_cxx11", PACKAGE = "Rcpp")) },
  stringi = function() c(stringi::stri_trans_toupper("straße"), tryCatch(stringi::stri_detect_regex("a", "("), error = function(e) "caught"), stringi::stri_sort(c("b", "A", "a"), locale = "en")),
  mvtnorm = function() round(mvtnorm::pmvnorm(upper = c(1, 1), sigma = diag(2))[1], 6),
  quadprog = function() quadprog::solve.QP(diag(2), c(1, 1), diag(2), c(0, 0))$solution,
  pkgconfig = function() pkgconfig::get_config("rzig.test.key", "default"),
  lattice = function() { p <- lattice::xyplot(dist ~ speed, cars); c(class(p), p$x.limits) },
  lifecycle = function() c(lifecycle::is_present(lifecycle::deprecated()), lifecycle::is_present(1)),
  Matrix = function() {
    m <- Matrix::Matrix(c(2, 1, 1, 3), 2)
    s <- Matrix::sparseMatrix(i = c(1, 2, 3, 3), j = c(1, 2, 1, 3), x = c(4, 5, 1, 6))
    c(as.numeric(Matrix::solve(m, c(1, 1))), round(as.numeric(Matrix::determinant(s)$modulus), 6), as.numeric(Matrix::solve(s, c(1, 1, 1))))
  },
  zoo = function() as.numeric(zoo::rollmean(zoo::zoo(c(1, 3, 5, 7, 9)), 3)),
  vctrs = function() c(vctrs::vec_ptype_full(vctrs::vec_c(1L, 2.5)), vctrs::vec_size(vctrs::vec_rbind(data.frame(a = 1), data.frame(a = 2)))),
  pillar = function() format(pillar::pillar(c(1.5, 22.25, 333), "x", width = 10)),
  tibble = function() { t <- tibble::tibble(a = 1:3, b = letters[1:3]); c(dim(tibble::add_row(t, a = 4L, b = "d")), format(t, width = 30)) }
)

for (p in names(answers)) {
  a <- tryCatch({
    suppressPackageStartupMessages(library(p, character.only = TRUE, lib.loc = lib))
    paste(format(answers[[p]]()), collapse = " ")
  }, error = function(e) paste("ERROR", conditionMessage(e)))
  cat(p, "\t", gsub("[\r\n]+", " | ", a), "\n", sep = "")
}
