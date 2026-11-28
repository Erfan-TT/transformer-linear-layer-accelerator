/*
 * C reference for the golden model check (model/check_model.py).
 *
 * The three kernels below are copied verbatim from the software baseline,
 * sw/external/kernels.h:
 *   k_matmul_i8_bt  (lines 43-52)
 *   k_linear_i8     (lines 71-79)
 *   k_requant_i8    (lines 215-222)
 * main() is new: it feeds them cases from stdin and prints the results.
 *
 * Build with -fwrapv. k_linear_i8 adds an int32 bias to an int32 sum, which
 * can overflow; signed overflow is undefined in C, -fwrapv makes it wrap
 * (two's complement), which is what the X-HEEP core and the RTL do.
 *
 * stdin:  n_cases, then per case
 *           rows n_in n_out mode shift
 *           x[rows*n_in]  w[n_out*n_in]  bias[n_out]   (decimal)
 *         mode bit 0 = requant, bit 1 = bias (the CFG register's bits)
 * stdout: per case, rows*n_out results on one line
 */
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>

/* ---- from kernels.h, unchanged ------------------------------------------ */

static inline void k_matmul_i8_bt(const int8_t *a, const int8_t *b, int32_t *c,
                                  int rows, int inner, int cols) {
    for (int i = 0; i < rows; i++)
        for (int j = 0; j < cols; j++) {
            int32_t acc = 0;
            for (int p = 0; p < inner; p++)
                acc += (int32_t)a[i * inner + p] * (int32_t)b[j * inner + p];
            c[i * cols + j] = acc;
        }
}

static inline void k_linear_i8(const int8_t *x, const int8_t *w,
                               const int32_t *bias, int32_t *y,
                               int rows, int n_in, int n_out) {
    k_matmul_i8_bt(x, w, y, rows, n_in, n_out);
    if (bias)
        for (int i = 0; i < rows; i++)
            for (int o = 0; o < n_out; o++)
                y[i * n_out + o] += bias[o];
}

static inline void k_requant_i8(const int32_t *acc, int8_t *out, int n, int shift) {
    for (int i = 0; i < n; i++) {
        int32_t v = acc[i] >> shift;
        if (v > 127) v = 127;
        if (v < -128) v = -128;
        out[i] = (int8_t)v;
    }
}

/* ---- driver ------------------------------------------------------------- */

static long read_long(void) {
    long v;
    if (scanf("%ld", &v) != 1) {
        fprintf(stderr, "linear_ref: malformed input\n");
        exit(2);
    }
    return v;
}

int main(void) {
    long n_cases = read_long();

    for (long c = 0; c < n_cases; c++) {
        int rows  = (int)read_long();
        int n_in  = (int)read_long();
        int n_out = (int)read_long();
        int mode  = (int)read_long();
        int shift = (int)read_long();

        int8_t  *x    = malloc((size_t)rows * n_in);
        int8_t  *w    = malloc((size_t)n_out * n_in);
        int32_t *bias = malloc(sizeof(int32_t) * n_out);
        int32_t *y    = malloc(sizeof(int32_t) * rows * n_out);
        int8_t  *y8   = malloc((size_t)rows * n_out);

        for (int i = 0; i < rows * n_in; i++)  x[i]    = (int8_t)read_long();
        for (int i = 0; i < n_out * n_in; i++) w[i]    = (int8_t)read_long();
        for (int i = 0; i < n_out; i++)        bias[i] = (int32_t)read_long();

        k_linear_i8(x, w, (mode & 2) ? bias : NULL, y, rows, n_in, n_out);

        if (mode & 1) {
            k_requant_i8(y, y8, rows * n_out, shift);
            for (int i = 0; i < rows * n_out; i++)
                printf("%d%c", y8[i], i + 1 < rows * n_out ? ' ' : '\n');
        } else {
            for (int i = 0; i < rows * n_out; i++)
                printf("%d%c", y[i], i + 1 < rows * n_out ? ' ' : '\n');
        }

        free(x); 
        free(w); 
        free(bias); 
        free(y); 
        free(y8);
    }
    return 0;
}
