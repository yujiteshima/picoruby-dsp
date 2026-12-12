#ifndef PICORUBY_DSP_H
#define PICORUBY_DSP_H

#include <stdint.h>
#include "arm_math.h"
#include "dsp_align.h"   /* interpolation and cross-correlation */

#ifdef __cplusplus
extern "C" {
#endif

typedef struct dsp_buffer {
  uint32_t   size;
  float32_t *data;
} dsp_buffer_t;

typedef struct dsp_fft {
  uint32_t                     size;
  arm_rfft_fast_instance_f32   inst;
} dsp_fft_t;

/* Which transform lengths this build accepts. Narrowing the range to a single
 * length lets the linker drop every other twiddle table. */
#ifndef PICORUBY_DSP_FFT_MIN
#define PICORUBY_DSP_FFT_MIN 32
#endif
#ifndef PICORUBY_DSP_FFT_MAX
#define PICORUBY_DSP_FFT_MAX 4096
#endif

/* Each length maps to a size-specific CMSIS-DSP init rather than the generic
 * arm_rfft_fast_init_f32(), whose switch over every length keeps all of them
 * alive: 83.6 KB of flash against 13.2 KB for a single fixed length. */
int  DSP_fft_size_supported(uint32_t n);
int  DSP_fft_init(dsp_fft_t *fft, uint32_t n);
void DSP_fft_forward(dsp_fft_t *fft, const float32_t *in, float32_t *out);

void DSP_hann_inplace(float32_t *buf, uint32_t n);

/* spec is the packed rfft output: [DC, Nyquist, re1, im1, re2, im2, ...].
 * mag must hold n/2 floats. mag[0] is |DC|; the Nyquist bin is not returned. */
void DSP_magnitude(const float32_t *spec, float32_t *mag, uint32_t n);

/* Index of the largest element at or after `skip`, or -1 if there is none.
 * Callers scanning a spectrum usually pass skip >= 1: DC and the lowest bins
 * carry the window's leakage and would otherwise win. */
int32_t DSP_argmax(const float32_t *data, uint32_t n, uint32_t skip);

float32_t DSP_mean(const float32_t *data, uint32_t n);

/* Subtracts the mean in place and returns what it subtracted. A series that
 * rides on a large offset (a distance sensor's standoff) leaks that offset
 * into the lowest bins; this removes it at the source. */
float32_t DSP_remove_mean_inplace(float32_t *buf, uint32_t n);

/* |X(omega)| of the n samples, omega in radians per sample (0..pi): the same
 * unnormalised magnitude DSP_magnitude gives for a bin, but at any frequency,
 * not only at multiples of 2*pi/n, and without a transform table. data is
 * left untouched. */
float32_t DSP_goertzel(const float32_t *data, uint32_t n, float32_t omega);

/* Least-squares polynomial through y[0..n-1] against x = 0, 1, ..., n-1.
 * degree is 1 or 2; coef receives degree+1 values, constant term first.
 * Returns 0 when there are not more samples than the degree. */
int DSP_polyfit(const float32_t *y, uint32_t n, int degree, double *coef);

#ifdef __cplusplus
}
#endif

#endif /* PICORUBY_DSP_H */
