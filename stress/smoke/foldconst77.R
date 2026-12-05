# foldconst77 (row smoke `@foldconst77.R`, b15-stress F37, R4-N5): the
# fixed-form constants flang computed at compile time against R's own
# values, relative, within 1e-13.
v <- foldconst77::values()
r <- c(4 * atan(1), acos(-1), 0.1^300)
err <- max(abs(v / r - 1))
print(rbind(f77 = v, R = r))
print(err)
err <= 1e-13
