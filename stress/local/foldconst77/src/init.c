/* foldconst77: the registration of its Fortran routine. */
#include <R.h>
#include <R_ext/RS.h>
#include <R_ext/Rdynload.h>

void F77_NAME(fold77)(double *v);

static const R_FortranMethodDef fortran[] = {
  {"fold77", (DL_FUNC) &F77_NAME(fold77), 1},
  {NULL, NULL, 0}
};

void R_init_foldconst77(DllInfo *dll) {
  R_registerRoutines(dll, NULL, NULL, fortran, NULL);
  R_useDynamicSymbols(dll, FALSE);
}
