/* foldconst: the registration of its two Fortran routines. */
#include <R.h>
#include <R_ext/RS.h>
#include <R_ext/Rdynload.h>

void F77_NAME(foldf90)(double *r4, double *r8);
void F77_NAME(fold77)(double *v);

static const R_FortranMethodDef fortran[] = {
  {"foldf90", (DL_FUNC) &F77_NAME(foldf90), 2},
  {"fold77", (DL_FUNC) &F77_NAME(fold77), 1},
  {NULL, NULL, 0}
};

void R_init_foldconst(DllInfo *dll) {
  R_registerRoutines(dll, NULL, NULL, fortran, NULL);
  R_useDynamicSymbols(dll, FALSE);
}
