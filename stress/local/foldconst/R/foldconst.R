values <- function() {
  a <- .Fortran(F_foldf90, r4 = double(5), r8 = double(5))
  list(r4 = a$r4, r8 = a$r8)
}
