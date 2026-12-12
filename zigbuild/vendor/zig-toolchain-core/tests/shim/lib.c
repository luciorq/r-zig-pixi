/* setjmp in one object, longjmp from deeper in the same object. */
#include <setjmp.h>

static jmp_buf jb;

static int depth(int n) {
  if (n == 0) longjmp(jb, 7);
  return depth(n - 1) + 1;
}

int lib_run(void) {
  int r = setjmp(jb);
  if (r) return r;
  return depth(3);
}
