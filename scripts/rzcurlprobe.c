/* rzcurlprobe: the system's libcurl as a package linked to it gets it,
   for scripts/tls-bind.R (b15-release F77, F80, R-D62 D1). No curl
   headers and no link to libcurl: dlopen() of its soname (linux
   libcurl.so.4, the lookup a DT_NEEDED entry makes; macOS
   /usr/lib/libcurl.4.dylib), then one HEAD request with libcurl's own
   trust (no CURLOPT_CAINFO). The few functions and option numbers it
   uses are declared here, as curl.h has them. Built by verify-bundle.sh
   with R CMD SHLIB (Makevars: PKG_LIBS = -ldl). */
#define _GNU_SOURCE
#include <dlfcn.h>
#include <string.h>
#include <Rinternals.h>
#ifdef __APPLE__
#include <stdint.h>
/* <mach-o/dyld.h>'s two functions: that header's enum DYLD_BOOL
   redefines R's TRUE and FALSE */
extern uint32_t _dyld_image_count(void);
extern const char *_dyld_get_image_name(uint32_t image_index);
#else
#include <link.h>
#endif

#define RZ_CURLOPT_TIMEOUT 13
#define RZ_CURLOPT_NOBODY 44
#define RZ_CURLOPT_URL 10002
#define RZ_CURLOPT_ERRORBUFFER 10010
#define RZ_CURL_ERROR_SIZE 256

typedef void *(*init_fn)(void);
typedef int (*setopt_fn)(void *, int, ...);
typedef int (*perform_fn)(void *);
typedef void (*cleanup_fn)(void *);
typedef const char *(*version_fn)(void);
typedef const char *(*strerror_fn)(int);

static SEXP result(int rc, const char *error, const char *version, const char *path)
{
    const char *names[] = {"rc", "error", "version", "path", ""};
    SEXP ans = PROTECT(mkNamed(VECSXP, names));
    SET_VECTOR_ELT(ans, 0, ScalarInteger(rc));
    SET_VECTOR_ELT(ans, 1, mkString(error ? error : ""));
    SET_VECTOR_ELT(ans, 2, mkString(version ? version : ""));
    SET_VECTOR_ELT(ans, 3, mkString(path ? path : ""));
    UNPROTECT(1);
    return ans;
}

/* .Call("rz_probe", lib, url): list(rc, error, version, path); rc -1:
   the library does not load (error: dlerror()), -2: a function is
   missing; else curl_easy_perform's CURLcode. The library stays loaded,
   as a package's would. */
SEXP rz_probe(SEXP lib, SEXP url)
{
    void *h = dlopen(CHAR(STRING_ELT(lib, 0)), RTLD_NOW | RTLD_LOCAL);
    if (!h) return result(-1, dlerror(), NULL, NULL);
    init_fn init = (init_fn) dlsym(h, "curl_easy_init");
    setopt_fn setopt = (setopt_fn) dlsym(h, "curl_easy_setopt");
    perform_fn perform = (perform_fn) dlsym(h, "curl_easy_perform");
    cleanup_fn cleanup = (cleanup_fn) dlsym(h, "curl_easy_cleanup");
    version_fn version = (version_fn) dlsym(h, "curl_version");
    strerror_fn str = (strerror_fn) dlsym(h, "curl_easy_strerror");
    if (!init || !setopt || !perform || !cleanup || !version || !str)
	return result(-2, "a curl_* function is missing", NULL, NULL);
    Dl_info info;
    const char *path = dladdr((void *) init, &info) && info.dli_fname ? info.dli_fname : "";
    char err[RZ_CURL_ERROR_SIZE] = "";
    void *c = init();
    if (!c) return result(-2, "curl_easy_init failed", version(), path);
    setopt(c, RZ_CURLOPT_URL, CHAR(STRING_ELT(url, 0)));
    setopt(c, RZ_CURLOPT_NOBODY, 1L);
    setopt(c, RZ_CURLOPT_TIMEOUT, 20L);
    setopt(c, RZ_CURLOPT_ERRORBUFFER, err);
    int rc = perform(c);
    cleanup(c);
    if (rc != 0 && !err[0]) {
	strncpy(err, str(rc), sizeof err - 1);
	err[sizeof err - 1] = 0;
    }
    return result(rc, err, version(), path);
}

/* .Call("rz_images"): the paths of the images loaded in this process
   (linux: dl_iterate_phdr; macOS: dyld's list). */
#ifdef __APPLE__
SEXP rz_images(void)
{
    uint32_t n = _dyld_image_count();
    SEXP ans = PROTECT(allocVector(STRSXP, n));
    for (uint32_t i = 0; i < n; i++) {
	const char *p = _dyld_get_image_name(i);
	SET_STRING_ELT(ans, i, mkChar(p ? p : ""));
    }
    UNPROTECT(1);
    return ans;
}
#else
static int count_one(struct dl_phdr_info *info, size_t size, void *data)
{
    (void) size;
    if (info->dlpi_name && info->dlpi_name[0]) (*(int *) data)++;
    return 0;
}

/* the names first (no R allocation inside the loader's lock) */
struct fill { const char **names; int i, n; };

static int fill_one(struct dl_phdr_info *info, size_t size, void *data)
{
    (void) size;
    struct fill *f = data;
    if (info->dlpi_name && info->dlpi_name[0] && f->i < f->n)
	f->names[f->i++] = info->dlpi_name;
    return 0;
}

SEXP rz_images(void)
{
    int n = 0;
    dl_iterate_phdr(count_one, &n);
    struct fill f = { (const char **) R_alloc(n > 0 ? n : 1, sizeof(char *)), 0, n };
    dl_iterate_phdr(fill_one, &f);
    SEXP ans = PROTECT(allocVector(STRSXP, f.i));
    for (int i = 0; i < f.i; i++) SET_STRING_ELT(ans, i, mkChar(f.names[i]));
    UNPROTECT(1);
    return ans;
}
#endif
