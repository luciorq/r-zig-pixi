# What configure (configure.win) recorded (inst/rfront.txt): one
# "<name>=<value>" line per front end it started.
front_ends <- function() {
  x <- readLines(system.file("rfront.txt", package = "rfront"))
  setNames(sub("^[^=]*=", "", x), sub("=.*", "", x))
}
# RF: the value src/Makevars' $(shell Rscript ...) passed to the compile
rf <- function() .Call(C_rf)
