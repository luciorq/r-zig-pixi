/* setjmp in a second object, so that a link can mix objects compiled by
   two different zigs. Prints "lib_run=7" and "ok", exits 0. */
#include <setjmp.h>
#include <stdio.h>

int lib_run(void);

static jmp_buf mb;

int main(void) {
  if (!setjmp(mb)) {
    printf("lib_run=%d\n", lib_run());
    longjmp(mb, 1);
  }
  puts("ok");
  return 0;
}
