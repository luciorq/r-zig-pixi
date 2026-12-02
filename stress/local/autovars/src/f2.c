/* autovars: a second file, compiled without f1-CPPFLAGS, and the
   registration. */
#include <Rinternals.h>
#include <R_ext/Rdynload.h>

#ifdef STEM
#error "STEM: f1-CPPFLAGS reached f2.c's compile"
#endif

SEXP f1(void);

static SEXP f2(void) { return ScalarInteger(2); }

static const R_CallMethodDef calls[] = {
  {"f1", (DL_FUNC) &f1, 0},
  {"f2", (DL_FUNC) &f2, 0},
  {NULL, NULL, 0}
};

void R_init_autovars(DllInfo *dll) {
  R_registerRoutines(dll, NULL, calls, NULL, NULL);
  R_useDynamicSymbols(dll, FALSE);
}
