#ifndef PICORUBY_DSP_ALIGN_H
#define PICORUBY_DSP_ALIGN_H

/* Bringing two series onto one time base and finding the lag between them.
 *
 * This is core code: plain C over plain buffers. It includes no mruby header
 * and no CMSIS header, allocates nothing, and reports errors as values, so
 * that a caller other than the mruby binding (src/mruby/dsp.c) can use it as
 * it stands. */

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef enum dsp_status {
  DSP_OK = 0,
  DSP_ERR_EMPTY,     /* a series or the output has no samples */
  DSP_ERR_STEP,      /* start or step is not finite, or step is not positive */
  DSP_ERR_ORDER,     /* sample times are not strictly increasing */
  DSP_ERR_LAGS,      /* the output does not hold 2 * max_lag + 1 values */
  DSP_ERR_OVERLAP    /* the output is one of the inputs */
} dsp_status_t;

/* A sentence for each status, for the caller to show or raise. Never NULL. */
const char *DSP_status_message(dsp_status_t st);

/* Linear interpolation of the n samples y onto the m evenly spaced positions
 *   start, start + step, ..., start + (m - 1) * step.
 *
 * x holds the position of each sample and must be strictly increasing. Pass
 * NULL for samples that are evenly spaced themselves: sample i then sits at
 * position i, and start and step are counted in samples.
 *
 * A position before the first sample takes the first sample's value, and one
 * after the last takes the last: the series is held, not extrapolated.
 * out must not be x or y. */
dsp_status_t DSP_interp_linear(const float *x, const float *y, uint32_t n,
                               double start, double step,
                               float *out, uint32_t m);

/* Cross-correlation of a (na samples) with b (nb samples):
 *   r[lag] = sum over i of a[i + lag] * b[i]
 * for lag = -max_lag .. max_lag, written to out[lag + max_lag]. m, the length
 * of out, is 2 * max_lag + 1 and so must be odd. Terms that fall outside
 * either series count as zero.
 *
 * If a is b delayed by d samples, the largest value is at lag = d.
 * a and b may be the same series; out must be neither. */
dsp_status_t DSP_xcorr(const float *a, uint32_t na,
                       const float *b, uint32_t nb,
                       float *out, uint32_t m);

#ifdef __cplusplus
}
#endif

#endif /* PICORUBY_DSP_ALIGN_H */
