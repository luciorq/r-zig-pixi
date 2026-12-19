/* par.dll for two-openmp-windows.R: a parallel sum, and how many threads ran it */
#include <omp.h>
void par_sum(double *x, int *n, double *s, int *nt)
{
    double t = 0; int k = 1;
#pragma omp parallel
    {
#pragma omp single
        k = omp_get_num_threads();
#pragma omp for reduction(+ : t)
        for (int i = 0; i < *n; i++) t += x[i];
    }
    *s = t; *nt = k;
}
