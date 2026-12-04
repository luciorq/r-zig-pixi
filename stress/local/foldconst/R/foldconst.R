values <- function() {
  a <- .Fortran(F_foldf90, r4 = double(5), r8 = double(5))
  b <- .Fortran(F_fold77, v = double(3))
  list(r4 = a$r4, r8 = a$r8, f77 = b$v)
}
