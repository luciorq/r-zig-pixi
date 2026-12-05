/* cgo: R's entry points to the Go archive's exports (go/lib.go), declared
   here rather than through cgo's generated header, which the archive's
   build writes only when it runs. */
#include <stdlib.h>
#include <Rinternals.h>
#include <R_ext/Rdynload.h>

extern int GoAdd(int a, int b);
extern long long GoSum(int n);
extern char *GoVersion(void);

static SEXP go_add(SEXP a, SEXP b) { return ScalarInteger(GoAdd(asInteger(a), asInteger(b))); }

static SEXP go_sum(SEXP n) { return ScalarReal((double) GoSum(asInteger(n))); }

static SEXP go_version(void) {
  char *v = GoVersion();
  SEXP r = PROTECT(mkString(v));
  free(v);
  UNPROTECT(1);
  return r;
}

static const R_CallMethodDef calls[] = {
  {"go_add", (DL_FUNC) &go_add, 2},
  {"go_sum", (DL_FUNC) &go_sum, 1},
  {"go_version", (DL_FUNC) &go_version, 0},
  {NULL, NULL, 0}
};

void R_init_cgo(DllInfo *dll) {
  R_registerRoutines(dll, NULL, calls, NULL, NULL);
  R_useDynamicSymbols(dll, FALSE);
}
