/* dso-fini-test <library> <ran|not-run>: dlopens the library, gives it
   a flag, dlcloses it, then checks whether the library's static
   destructor ran at dlclose. "ran": it must have (linked with the
   shim); the program then exits normally, which also runs glibc's exit
   handlers. "not-run": it must not have (linked without the shim); the
   program then leaves with _exit, as a normal exit would call the
   destructor after its code was unmapped and crash. Prints one line and
   exits 0 when the expectation holds, 1 otherwise. */
#include <dlfcn.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

static int flag;

int main(int argc, char **argv) {
  if (argc != 3) {
    fprintf(stderr, "usage: %s <library> <ran|not-run>\n", argv[0]);
    return 2;
  }
  int want = strcmp(argv[2], "ran") == 0;
  void *h = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL);
  if (!h) {
    fprintf(stderr, "dlopen: %s\n", dlerror());
    return 1;
  }
  void (*set_flag)(int *) = (void (*)(int *))dlsym(h, "set_flag");
  if (!set_flag) {
    fprintf(stderr, "dlsym: %s\n", dlerror());
    return 1;
  }
  set_flag(&flag);
  if (dlclose(h) != 0) {
    fprintf(stderr, "dlclose: %s\n", dlerror());
    return 1;
  }
  printf("%s: destructor %s at dlclose\n", argv[2], flag ? "ran" : "did not run");
  fflush(stdout);
  if (flag != want) {
    if (want)
      fprintf(stderr, "error: the static destructor did not run at dlclose with the shim\n");
    else
      fprintf(stderr, "error: the static destructor ran at dlclose without the shim: "
                      "zig's shared links may no longer need it\n");
    return 1;
  }
  if (!want) _exit(0);
  return 0;
}
