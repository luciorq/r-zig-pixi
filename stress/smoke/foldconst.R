# foldconst (row smoke `@foldconst.R`, b15-stress F37): the constants
# flang computed at compile time against R's own values, relative:
# real(4) within 1e-6 (float's precision), real(8) within 1e-13.
v <- foldconst::values()
r <- c(4 * atan(1), acos(-0.5), log(2), exp(1), 2^-52.5)
f77 <- c(4 * atan(1), acos(-1), 0.1^300)
err <- c(r4 = max(abs(v$r4 / r - 1)), r8 = max(abs(v$r8 / r - 1)), f77 = max(abs(v$f77 / f77 - 1)))
print(rbind(r4 = v$r4, r8 = v$r8, R = r))
print(rbind(f77 = v$f77, R = f77))
print(err)
all(err <= c(1e-6, 1e-13, 1e-13))
