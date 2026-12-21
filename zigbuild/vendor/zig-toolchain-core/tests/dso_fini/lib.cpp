// A shared library with a C++ static object whose destructor writes to
// the int the caller gave set_flag. The constructor registers the
// destructor with __cxa_atexit and this library's __dso_handle.
static int *flag;

struct Marker {
  ~Marker() {
    if (flag) *flag = 1;
  }
};

static Marker marker;

extern "C" void set_flag(int *p) { flag = p; }
