/* autovars: STEM comes from src/Makevars.win's f1-CPPFLAGS only. */
#include <Rinternals.h>

#ifndef STEM
#error "STEM: f1-CPPFLAGS did not reach f1.c's compile ($($*-CPPFLAGS) in Makeconf.win's ALL_CPPFLAGS)"
#endif

SEXP f1(void) { return ScalarInteger(STEM); }
