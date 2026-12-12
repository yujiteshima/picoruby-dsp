/* Core: no mruby header, no CMSIS header. See include/dsp_align.h. */
#include <math.h>
#include <stddef.h>
#include "../include/dsp_align.h"

const char *
DSP_status_message(dsp_status_t st)
{
  switch (st) {
    case DSP_OK:          return "ok";
    case DSP_ERR_EMPTY:   return "a series has no samples";
    case DSP_ERR_STEP:    return "start and step must be finite, and step positive";
    case DSP_ERR_ORDER:   return "sample times must be strictly increasing";
    case DSP_ERR_LAGS:    return "the correlation buffer must hold 2 * max_lag + 1 values";
    case DSP_ERR_OVERLAP: return "the output buffer must not be one of the inputs";
  }
  return "unknown error";
}

dsp_status_t
DSP_interp_linear(const float *x, const float *y, uint32_t n,
                  double start, double step, float *out, uint32_t m)
{
  uint32_t j = 0;   /* x[j] < p <= x[j + 1] for the position in hand */

  if (n == 0 || m == 0) return DSP_ERR_EMPTY;
  if (!isfinite(start) || !isfinite(step) || !(step > 0.0)) return DSP_ERR_STEP;
  if (out == y || out == x) return DSP_ERR_OVERLAP;
  if (x) {
    /* Written so that a NaN among the times fails the test as well. */
    if (!isfinite(x[0])) return DSP_ERR_ORDER;
    for (uint32_t i = 1; i < n; i++) {
      if (!(x[i] > x[i - 1]) || !isfinite(x[i])) return DSP_ERR_ORDER;
    }
  }

  /* The position is kept in double: at 200 Hz a float32 time runs out of
   * digits for the fraction within a few minutes. The blend itself is
   * float32, like everything else per sample. */
  for (uint32_t k = 0; k < m; k++) {
    const double p = start + step * (double)k;
    if (x == NULL) {
      if (p <= 0.0) {
        out[k] = y[0];
      } else if (p >= (double)(n - 1)) {
        out[k] = y[n - 1];
      } else {
        const uint32_t i = (uint32_t)p;
        const float f = (float)(p - (double)i);
        out[k] = y[i] + f * (y[i + 1] - y[i]);
      }
    } else {
      if (p <= (double)x[0]) {
        out[k] = y[0];
      } else if (p >= (double)x[n - 1]) {
        out[k] = y[n - 1];
      } else {
        /* Positions only move forward, so the search does too: one pass
         * over x for the whole output. p < x[n - 1] keeps j + 1 in range. */
        while ((double)x[j + 1] < p) j++;
        {
          const double x0 = (double)x[j];
          const float f = (float)((p - x0) / ((double)x[j + 1] - x0));
          out[k] = y[j] + f * (y[j + 1] - y[j]);
        }
      }
    }
  }
  return DSP_OK;
}

dsp_status_t
DSP_xcorr(const float *a, uint32_t na, const float *b, uint32_t nb,
          float *out, uint32_t m)
{
  int64_t max_lag;

  if (na == 0 || nb == 0) return DSP_ERR_EMPTY;
  if ((m & 1u) == 0) return DSP_ERR_LAGS;
  if (out == a || out == b) return DSP_ERR_OVERLAP;

  /* Computed directly, one sum per lag. An FFT would win for lags in the
   * thousands, but it needs power-of-two lengths and two more buffers, and
   * aligning two sensors asks for a few hundred lags at most. */
  max_lag = (int64_t)(m / 2);
  for (int64_t lag = -max_lag; lag <= max_lag; lag++) {
    /* i runs over the b samples that have a partner a[i + lag]. */
    const int64_t lo = lag < 0 ? -lag : 0;
    const int64_t hi = (int64_t)na - lag < (int64_t)nb ? (int64_t)na - lag : (int64_t)nb;
    float sum = 0.0f;
    for (int64_t i = lo; i < hi; i++) sum += a[i + lag] * b[i];
    out[lag + max_lag] = sum;
  }
  return DSP_OK;
}
