# rstan (row smoke `@rstan.R`): compile and sample a one-parameter model.
# The model compiles through inline's R CMD SHLIB (rzig build). inline's
# compileCode keeps that command's output (errmsg) only for its error, cut
# to the last warning.length characters, and drops it after a success. A
# tracer at its `unlink(errfile)` step prints all of it, after a success
# too (chore-release-12 M-2: the compiler's error on Windows; CI6: rzig's
# `rzig build: R CMD SHLIB, tier 1` line under --trace). An exit tracer
# would not run: compileCode's own on.exit() replaces it. message(), not
# cat(): rstan sinks stdout while it compiles.
cc <- get("compileCode", asNamespace("inline"))
at <- which(vapply(as.list(body(cc)), function(e) startsWith(deparse(e)[1], "unlink(errfile)"), NA))
if (length(at) == 1) {
  trace("compileCode", where = asNamespace("inline"), at = at, print = FALSE,
        tracer = quote(message("inline's R CMD SHLIB output:\n", errmsg)))
} else message("inline's compileCode has no unlink(errfile) step: its output is not shown")
# Windows: rstan 2.32.7's plugin (R/plugin.R:63) puts -std=c++1y after
# R's -std=gnu++17, and StanHeaders 2.39 needs C++17 (std::void_t; Rtools'
# gcc fails the same way, b13-rzig F2): a user Makevars puts -std=gnu++17
# back last, through CXX17FLAGS, which R's compile line has after the
# plugin's flags (b15-stress ST9, decision U-S6 a; fix-stress-round1 round
# 2 sampled this way). The model's compile only: the run's own
# R_MAKEVARS_USER is restored after it.
if (.Platform$OS.type == "windows") {
  mv <- tempfile(fileext = ".mk")
  writeLines("CXX17FLAGS += -std=gnu++17", mv)
  old_mv <- Sys.getenv("R_MAKEVARS_USER", unset = NA)
  Sys.setenv(R_MAKEVARS_USER = mv)
}
m <- stan_model(model_code = "parameters { real y; } model { y ~ normal(0, 1); }")
if (.Platform$OS.type == "windows") if (is.na(old_mv)) Sys.unsetenv("R_MAKEVARS_USER") else Sys.setenv(R_MAKEVARS_USER = old_mv)
if (length(at) == 1) untrace("compileCode", where = asNamespace("inline"))
f <- sampling(m, chains = 1, iter = 400, refresh = 0, seed = 1)
abs(mean(as.matrix(f)[, "y"])) < 0.5
