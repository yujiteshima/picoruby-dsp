/* Portable numeric kernel. Identical source on POSIX and RP2350; only the
 * compiler flags differ (see mrbgem.rake). */
#include <math.h>
#include "../include/dsp.h"

/* Each enabled length drags in its own twiddle and bit-reversal tables, and the
 * linker cannot drop them because any of them may be asked for at run time.
 * Measured in the pico2_w firmware: all eight lengths cost 88 KB of flash, one
 * length costs 13 KB. Narrow the range with PICORUBY_DSP_FFT_MIN/MAX when the
 * application only ever uses one. */
#define DSP_FFT_ENABLED(n) \
  (PICORUBY_DSP_FFT_MIN <= (n) && (n) <= PICORUBY_DSP_FFT_MAX)

int
DSP_fft_size_supported(uint32_t n)
{
  switch (n) {
#if DSP_FFT_ENABLED(32)
    case 32:
#endif
#if DSP_FFT_ENABLED(64)
    case 64:
#endif
#if DSP_FFT_ENABLED(128)
    case 128:
#endif
#if DSP_FFT_ENABLED(256)
    case 256:
#endif
#if DSP_FFT_ENABLED(512)
    case 512:
#endif
#if DSP_FFT_ENABLED(1024)
    case 1024:
#endif
#if DSP_FFT_ENABLED(2048)
    case 2048:
#endif
#if DSP_FFT_ENABLED(4096)
    case 4096:
#endif
      return 1;
    default:
      return 0;
  }
}

int
DSP_fft_init(dsp_fft_t *fft, uint32_t n)
{
  arm_status st;

  switch (n) {
#if DSP_FFT_ENABLED(32)
    case 32:   st = arm_rfft_fast_init_32_f32(&fft->inst);   break;
#endif
#if DSP_FFT_ENABLED(64)
    case 64:   st = arm_rfft_fast_init_64_f32(&fft->inst);   break;
#endif
#if DSP_FFT_ENABLED(128)
    case 128:  st = arm_rfft_fast_init_128_f32(&fft->inst);  break;
#endif
#if DSP_FFT_ENABLED(256)
    case 256:  st = arm_rfft_fast_init_256_f32(&fft->inst);  break;
#endif
#if DSP_FFT_ENABLED(512)
    case 512:  st = arm_rfft_fast_init_512_f32(&fft->inst);  break;
#endif
#if DSP_FFT_ENABLED(1024)
    case 1024: st = arm_rfft_fast_init_1024_f32(&fft->inst); break;
#endif
#if DSP_FFT_ENABLED(2048)
    case 2048: st = arm_rfft_fast_init_2048_f32(&fft->inst); break;
#endif
#if DSP_FFT_ENABLED(4096)
    case 4096: st = arm_rfft_fast_init_4096_f32(&fft->inst); break;
#endif
    default:   return 0;
  }
  if (st != ARM_MATH_SUCCESS) return 0;
  fft->size = n;
  return 1;
}

void
DSP_fft_forward(dsp_fft_t *fft, const float32_t *in, float32_t *out)
{
  /* arm_rfft_fast_f32 scribbles over its input, so the caller owns the copy. */
  arm_rfft_fast_f32(&fft->inst, (float32_t *)in, out, 0);
}

void
DSP_hann_inplace(float32_t *buf, uint32_t n)
{
  if (n < 2) return;
  const float32_t k = 2.0f * (float32_t)M_PI / (float32_t)(n - 1);
  for (uint32_t i = 0; i < n; i++) {
    buf[i] *= 0.5f * (1.0f - cosf(k * (float32_t)i));
  }
}

void
DSP_magnitude(const float32_t *spec, float32_t *mag, uint32_t n)
{
  const uint32_t nbins = n / 2;
  mag[0] = fabsf(spec[0]);
  for (uint32_t k = 1; k < nbins; k++) {
    const float32_t re = spec[2 * k];
    const float32_t im = spec[2 * k + 1];
    mag[k] = sqrtf(re * re + im * im);
  }
}

int32_t
DSP_argmax(const float32_t *data, uint32_t n, uint32_t skip)
{
  uint32_t best;
  float32_t bv;

  if (skip >= n) return -1;
  best = skip;
  bv = data[skip];
  for (uint32_t i = skip + 1; i < n; i++) {
    if (data[i] > bv) {
      bv = data[i];
      best = i;
    }
  }
  return (int32_t)best;
}

float32_t
DSP_mean(const float32_t *data, uint32_t n)
{
  /* Summed in double: 4096 samples of a few hundred millimetres each lose
   * the low digits of a float32 running total. One soft-float add per
   * sample on the M33, once per window. */
  double sum = 0.0;
  if (n == 0) return 0.0f;
  for (uint32_t i = 0; i < n; i++) sum += (double)data[i];
  return (float32_t)(sum / (double)n);
}

float32_t
DSP_remove_mean_inplace(float32_t *buf, uint32_t n)
{
  const float32_t m = DSP_mean(buf, n);
  for (uint32_t i = 0; i < n; i++) buf[i] -= m;
  return m;
}

float32_t
DSP_goertzel(const float32_t *data, uint32_t n, float32_t omega)
{
  /* The textbook recurrence s[k] = x[k] + 2cos(w) s[k-1] - s[k-2] subtracts
   * two nearly equal numbers when w is close to 0 or pi, and in float32 the
   * error grows with n squared -- exactly the low-frequency, long-window
   * case this exists for. Reinsch's form carries the difference (near 0) or
   * the sum (near pi) of consecutive states instead, and stays accurate. */
  const float32_t c = cosf(omega);
  float32_t s = 0.0f;   /* s[k-1] */
  float32_t d = 0.0f;   /* s[k-1] - s[k-2], or s[k-1] + s[k-2] */
  float32_t p;

  if (c > 0.0f) {
    const float32_t h = sinf(0.5f * omega);
    const float32_t kappa = -4.0f * h * h;          /* 2cos(w) - 2 */
    for (uint32_t i = 0; i < n; i++) {
      d = data[i] + kappa * s + d;
      s = s + d;
    }
    /* s2 = s - d */
    p = d * d - kappa * s * (s - d);
  } else {
    const float32_t h = cosf(0.5f * omega);
    const float32_t kappa = 4.0f * h * h;           /* 2cos(w) + 2 */
    for (uint32_t i = 0; i < n; i++) {
      d = data[i] + kappa * s - d;
      s = d - s;
    }
    /* s2 = d - s */
    p = d * d - kappa * s * (d - s);
  }
  return p > 0.0f ? sqrtf(p) : 0.0f;
}

int
DSP_polyfit(const float32_t *y, uint32_t n, int degree, double *coef)
{
  /* Fit against u = x - m, m the middle of the range: the odd moments of u
   * vanish, so the normal equations fall apart into a 1x1 and a 2x2 and
   * there is no matrix to invert. It is also what keeps this conditioned --
   * raw x^4 at n=4096 reaches 2.8e14 per term. Double throughout: this runs
   * once per window, not once per sample. */
  const double m = 0.5 * (double)(n - 1);
  double s2 = 0.0, s4 = 0.0, t0 = 0.0, t1 = 0.0, t2 = 0.0;
  double c0, c1, c2;

  if (degree < 1 || degree > 2 || n <= (uint32_t)degree) return 0;

  for (uint32_t i = 0; i < n; i++) {
    const double u = (double)i - m;
    const double uu = u * u;
    const double v = (double)y[i];
    s2 += uu;
    s4 += uu * uu;
    t0 += v;
    t1 += u * v;
    t2 += uu * v;
  }

  c1 = t1 / s2;
  if (degree == 1) {
    c0 = t0 / (double)n;
    coef[0] = c0 - c1 * m;
    coef[1] = c1;
    return 1;
  }

  {
    const double det = (double)n * s4 - s2 * s2;
    c2 = ((double)n * t2 - s2 * t0) / det;
    c0 = (s4 * t0 - s2 * t2) / det;
  }
  /* Back from powers of (x - m) to powers of x. */
  coef[0] = c0 - c1 * m + c2 * m * m;
  coef[1] = c1 - 2.0 * c2 * m;
  coef[2] = c2;
  return 1;
}
