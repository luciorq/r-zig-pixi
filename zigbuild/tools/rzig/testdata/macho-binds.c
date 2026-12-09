/* rzig bindcheck's fixtures (b16 T2, F-macho-addend): data pointers zig
   0.17.1's Mach-O linker binds with a wrong addend, in an R package's
   shape (-dynamiclib -undefined dynamic_lookup). Default: weak data and
   an import, slots at +0 +4 +16 (same-symbol), and a weak function that
   code calls (its slot holds the stub: stub-ok). -DCARRY: a weak bind in
   __DATA_CONST at +12 first (segment-carry). -DHIDE: every definition
   hidden, no import: nothing bound wrong. bindcheck_sum keeps every table.
   Built as bindcheck.zig says, into testdata/macho-<case>-<arch>.so. */
#define A16(b) {b, b + 1, b + 2, b + 3, b + 4, b + 5, b + 6, b + 7, b + 8, b + 9, b + 10, b + 11, b + 12, b + 13, b + 14, b + 15}
#ifdef HIDE
#define V __attribute__((visibility("hidden")))
#else
#define V __attribute__((visibility("default")))
#endif
#define WEAK __attribute__((weak))
#define RD(t, i) (*((const int *const volatile *)(t))[i])

V WEAK const int bw_a[16] = A16(100);
V const int *const t_a[3] = {&bw_a[0], &bw_a[1], &bw_a[4]};

V WEAK __attribute__((noinline)) int bw_f(int x) { return x + 1; }
V int (*const t_f[1])(int) = {bw_f};

#ifdef CARRY
V WEAK const int bw_s1[16] = A16(200);
V __attribute__((section("__DATA_CONST,__const"))) const int *const t_s1[1] = {&bw_s1[3]};
#endif

#ifndef HIDE
extern int bimp[16];
V const int *const t_i[3] = {&bimp[0], &bimp[1], &bimp[4]};
#endif

__attribute__((visibility("default"))) long bindcheck_sum(int x) {
  long s = bw_f(x);
  for (int i = 0; i < 3; i++) s += RD(t_a, i);
  s += ((int (*volatile const *)(int))t_f)[0](x);
#ifdef CARRY
  s += RD(t_s1, 0);
#endif
#ifndef HIDE
  for (int i = 0; i < 3; i++) s += RD(t_i, i);
#endif
  return s;
}
