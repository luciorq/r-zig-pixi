/* rfront: RF, the value src/Makevars' $(shell Rscript ...) printed. */
#include <Rinternals.h>
#include <R_ext/Rdynload.h>

#ifndef RF
#error "RF: src/Makevars' $(shell Rscript ...) did not reach the compile"
#endif

static SEXP rf(void) { return ScalarInteger(RF); }

static const R_CallMethodDef calls[] = {
  {"rf", (DL_FUNC) &rf, 0},
  {NULL, NULL, 0}
};

void R_init_rfront(DllInfo *dll) {
  R_registerRoutines(dll, NULL, calls, NULL, NULL);
  R_useDynamicSymbols(dll, FALSE);
}
