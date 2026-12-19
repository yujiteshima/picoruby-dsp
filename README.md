# picoruby-dsp

A numerical / signal-processing layer for [PicoRuby](https://github.com/picoruby/picoruby).

PicoRuby ships peripheral gems for GPIO, I2C, SPI, ADC and PWM, and it ships
finished signal-processing appliances such as `picoruby-pitchdetector` (YIN, in
the time domain). What it does not ship is the layer underneath those: a typed
contiguous float buffer, an FFT, and the handful of operations that turn a
window of samples into a frequency. That is what this gem is.

Status: **v0.2.0.**

Builds against the mruby VM, whether that VM is embedded in PicoRuby or is
plain mruby:

| host | status |
|---|---|
| PicoRuby, POSIX build | works |
| PicoRuby, R2P2 on pico2 / pico2_w (RP2350) | works, with the FPU enabled |
| plain mruby (tested against 4.0.0 and 3.4.0) | works |
| PicoRuby `femtoruby` / mruby-c VM | not supported (compile-time error) |

Nothing here reaches into PicoRuby-internal API — the binding is stock mruby C
API, and there is no `ports/` directory — so the same tree serves all three.

## Example

```ruby
require 'dsp'

fft = DSP::FFT.new(1024)
buf = DSP::Buffer.new(1024)

1024.times { |i| buf[i] = Math.sin(2 * Math::PI * 440 * i / 8000.0) }

spectrum = fft.forward!(buf.hann!)
spectrum.peak_frequency(sample_rate: 8000)  #=> 439.59...
```

## API

| Class | Method | Where it runs |
|---|---|---|
| `DSP::Buffer` | `.new(size)`, `#[]`, `#[]=`, `#size`, `#to_a`, `#set_array` | C |
| | `#hann!`, `#argmax(skip = 0)` | C |
| | `#mean`, `#remove_mean!` | C |
| | `#goertzel_rad(omega)`, `#polyfit(degree, first = 0, count = rest)` | C |
| | `#interp_into(out, start, step, times = nil)`, `#xcorr_into(out, other)` | C |
| | `.from_array`, `#each`, `#max` | Ruby |
| | `#goertzel(freq, sample_rate:)`, `#goertzel_peak(from, to, sample_rate:, steps: 64)` | Ruby over C |
| | `#interp(count, start, step, times = nil)`, `#xcorr(other, max_lag)`, `#lag(other, max_lag, corr: nil)` | Ruby over C |
| `DSP::FFT` | `.new(size)`, `#size`, `#forward!(buffer)` | C (CMSIS-DSP) |
| `DSP::Spectrum` | `#magnitude_into(buffer)`, `#size`, `#bins` | C |
| | `#magnitude`, `#peak_frequency(sample_rate:, min_bin: 1, mag: nil)`, `#bin_width(sample_rate:)` | Ruby |

Supported FFT sizes: 32, 64, 128, 256, 512, 1024, 2048, 4096.

**`FFT#forward!` overwrites the buffer it is given.** CMSIS-DSP's
`arm_rfft_fast_f32` uses its input as scratch space, and this gem does not copy
it — on a board where the largest free block is a few kilobytes, a hidden copy
is worse than a bang. Refill the buffer before reusing it.

**Steady-state loops should not allocate.** `#magnitude` returns a fresh
Buffer per call; ten of those at N=2048 outran the GC on the board and died
in `NoMemoryError`. `#magnitude_into(buf)` writes into a buffer you keep, and
`peak_frequency(..., mag: buf)` threads it through the peak search:

```ruby
mag = DSP::Buffer.new(fft.size / 2)
loop do
  refill(buf)                      # e.g. from a sensor
  f = fft.forward!(buf.hann!).peak_frequency(sample_rate: RATE, mag: mag)
  GC.start                         # the Spectrum is this pass's only garbage
end
```

## One frequency, without the FFT

An FFT of N samples answers at multiples of `sample_rate / N` and nowhere
else. For a slow signal that is coarse: a 1 m pendulum swings at 0.498 Hz,
and ten seconds of samples give bins 0.098 Hz apart.

`Buffer#goertzel` evaluates the same sum at any single frequency, and
`#goertzel_peak` scans a range of them:

```ruby
buf.remove_mean!.hann!
f = buf.goertzel_peak(0.2, 2.0, sample_rate: 50, steps: 90)   # 0.02 Hz apart
```

Same 512 samples, both methods, scored on the g they imply (simulated
pendulum with 3 mm of sensor noise, six seeds, in
[picoruby-pono_tsd](https://github.com/yujiteshima/picoruby-pono_tsd)'s
host tests):

| | error in g |
|---|---|
| `FFT#forward!` + `peak_frequency` | −0.8 … −1.2 % |
| `goertzel_peak` | −0.18 … +0.20 % |

What it costs is `steps + 1` passes over the buffer, so it is for finding
one tone, not for a spectrum. It allocates nothing, leaves the buffer as it
was, and takes any length — not only a power of two.

At a bin frequency `goertzel` agrees with `Spectrum#magnitude` (the tests
hold them equal). The recurrence is Reinsch's form, not the textbook one:
in float32 the textbook form loses accuracy as the frequency approaches 0
or Nyquist, which is exactly where this is used. Against a double-precision
reference at 0.4985 Hz / 200 Hz over 4096 samples, the error is 7 × 10⁻⁷.

`#goertzel` raises `ArgumentError` outside `0..sample_rate / 2`, and
`#goertzel_peak` returns `nil` if `steps < 2` or `to <= from`.

`#remove_mean!` is the other half of working at low frequency: a distance
series rides on its standoff, and that offset leaks into every low
candidate unless it is taken out first.

## A line or a parabola through the samples

```ruby
c0, c1, c2 = buf.polyfit(2)            # y = c0 + c1*i + c2*i*i, i in samples
c0, c1     = buf.polyfit(1, 40, 100)   # 100 samples starting at 40; i counts from 0
```

Least squares, degree 1 or 2 (requiring more than `degree` samples), in C and in double. With distance samples of
a falling object, `2 * c2 * sample_rate**2` is g; with degree 1, `c1 *
sample_rate` is a speed.

## Two sensors, one time base

A camera's brightness series comes at about 30 frames a second, at whatever
times the frames arrived; a single-point LiDAR's comes at 200 Hz. Before
their FFT peaks can be compared, both have to be on one time base, and it
helps to know how far apart they are on it.

```ruby
# cam: one brightness value per frame; cam_t: when each frame was taken, in
# seconds from the start of the window. lidar: 512 samples at 200 Hz.
cam200 = cam.interp(512, 0.0, 1.0 / 200, cam_t)       # camera, at 200 Hz
d = cam200.remove_mean!.lag(lidar.remove_mean!, 10)   # in samples, a Float, or nil
d / 200.0 if d                                        # the camera is this many seconds behind
```

`#interp` reads a series at evenly spaced positions by linear
interpolation. With a buffer of sample times, as above, `start` and `step`
are in the unit of those times, which must be strictly increasing. Without
one, they count samples: `buf.interp(n, 0.0, 30.0 / 200)` takes an evenly
sampled 30 Hz series to 200 Hz. Positions before the first sample or after
the last take the end value; nothing is extrapolated. Times are float32
like every other sample, so count them from the start of the window, not
from 1970.

`#xcorr(other, max_lag)` is the cross-correlation at lags
`-max_lag..max_lag`: element `k` is the sum of `self[i + lag] * other[i]`
at `lag = k - max_lag`, not normalised. `#lag` is where it peaks, refined
by a parabola through the peak and its two neighbours, so it resolves a
fraction of a sample (a pulse 12.3 samples late comes back as 12.2996).
It is positive when `self` is the later of the two.

`#lag` returns `nil`, as `peak_frequency` and `goertzel_peak` do, when
there is no peak to report: the largest correlation is at `-max_lag` or
`max_lag` (the true lag is out of range, so `max_lag` must be larger than
the lag you expect, not equal to it), nothing correlates above zero (a
flat series, or two that never move together), or a NaN or an infinity
among the samples reached the peak.

Four things decide whether a lag that does come back means anything:

- **Take the mean out of both series first.** Two series riding on offsets
  correlate best where they overlap most, which is lag 0.
- **Both series must move the same way.** `#lag` looks for the largest
  positive correlation. Whether brightness rises or falls as a blade comes
  nearer depends on the scene, and if it falls where the distance rises,
  negate one series before asking. For a periodic signal an inverted
  series is indistinguishable from one shifted by half a period, so
  nothing here can notice: brightness inverted and 4 samples late, at
  8 Hz and 200 Hz, comes back as −8.47, not 4.
- **Keep `max_lag` under half a period.** A periodic signal matches itself
  again one period later. The fan at 8 Hz and 200 Hz repeats every 25
  samples, hence the 10 above.
- **The window needs several periods of the signal.** The sums are raw,
  so every lag away from 0 has fewer terms, and that pulls the peak toward
  0. The pull grows with the period and shrinks with the number of periods
  in the window. Sines with a true lag of 4.30 samples at 200 Hz,
  `max_lag` 10:

  | | 512 samples | 2048 samples |
  |---|---|---|
  | 8 Hz | 4.27 (20 periods) | 4.29 (82 periods) |
  | 2 Hz | 4.20 (5 periods) | 4.28 (20 periods) |
  | 1 Hz | 4.01 (2.6 periods) | 3.84 (10 periods) |
  | 0.5 Hz | 0.32 (1.3 periods) | 3.52 (5 periods) |

  Dividing each sum by its number of terms does not reliably undo this.

`#interp_into(out, ...)`, `#xcorr_into(out, other)` and `lag(..., corr:)`
write into buffers you keep, so that a loop does not allocate a Buffer
per pass. That is the allocation that matters, kilobytes at a time; it
is not none at all. On a build where a Float is a heap object (pico2:
32-bit word boxing with a double `mrb_float`), `#lag` still makes a few
of them per call, as `peak_frequency(mag:)` does.

The correlation is computed directly, one sum per lag, so it takes any
lengths and costs `size × (2 × max_lag + 1)` multiply-adds. On an M-series
Mac under plain mruby 4.0.0, against the same loops written in Ruby over
the `Buffer` (`bench/align_bench.rb`):

| 2048 samples at 200 Hz | C | Ruby loop | |
|---|---|---|---|
| `interp_into`, 309 frames with times | 0.0025 ms | 0.68 ms | 271× |
| `xcorr_into`, 201 lags | 0.203 ms | 24.6 ms | 121× |

## Three things worth knowing

**Anything that loops once per sample belongs in C.** `#argmax` started as a
Ruby `while` loop and it cost more than the FFT it was scanning — the loop pays
a method dispatch per element, the FFT pays none. Moving it to C, measured with
`bench/fft_bench.rb`:

| N | POSIX Ruby | POSIX C | | RP2350 Ruby | RP2350 C | |
|---|---|---|---|---|---|---|
| 256 | 0.0046 ms | 0.0001 ms | 30.6× | 2.514 ms | 0.0308 ms | **81.6×** |
| 512 | 0.0086 ms | 0.0003 ms | 32.4× | 4.887 ms | 0.0478 ms | **102.2×** |
| 1024 | 0.0163 ms | 0.0005 ms | 32.2× | 9.646 ms | 0.0675 ms | **142.9×** |
| 2048 | 0.0304 ms | 0.0010 ms | 31.1× | 19.222 ms | 0.1187 ms | **161.9×** |

POSIX is an M-series Mac; RP2350 is a Pico 2 W running R2P2. The gap widens on
the microcontroller, and widens further with N because the C call's fixed
overhead amortises. On the board the Ruby loop costs 4.4–7.1× the FFT it is
scanning.

**A sample buffer costs 4 bytes per sample here and 16 in a Ruby Array.**
`mrb_value` under `MRB_NO_BOXING` with `MRB_INT64` is a double plus a type tag,
padded to 16 bytes. That matters more than it sounds, because R2P2's heap
fragments as it runs and what you can allocate is bounded by the largest
contiguous block, not by the free total:

| largest free block | `Buffer` 1024 (4 KB) | `Buffer` 2048 (8 KB) | `Array` 1024 (16 KB) | `Array` 2048 (32 KB) |
|---|---|---|---|---|
| 88 KB (fresh boot) | fits | fits | fits | fits |
| 27 KB (after a benchmark run) | fits | fits | fits | **fails** |
| 5.8 KB (after a long session) | fits | **fails** | **fails** | **fails** |

So an `Array` hits the wall one size earlier than a `Buffer`, and it hits it
sooner as the heap ages — the same code can work at boot and fail an hour later.
`Buffer#set_array` is a convenience for hosts with room; on the board, fill the
buffer directly or hand it to a DMA capture.

**Every FFT length you leave enabled costs flash.** `DSP::FFT.new(n)` takes its
length at run time, so the linker has to keep the twiddle and bit-reversal
tables for every length the build accepts. Measured as the delta on a pico2_w
R2P2 firmware image:

| build | firmware `.bin` | delta |
|---|---|---|
| without this gem | 2,354,152 B | — |
| all eight lengths (32–4096) | 2,442,504 B | +86 KB |
| `PICORUBY_DSP_FFT_MIN=MAX=1024` | 2,371,960 B | +17.4 KB |

If your application only ever uses one length, pin it:

```sh
PICORUBY_DSP_FFT_MIN=1024 PICORUBY_DSP_FFT_MAX=1024 rake
```

`DSP_fft_init` dispatches to `arm_rfft_fast_init_1024_f32` rather than the
generic `arm_rfft_fast_init_f32(&S, n)` — the generic one switches over all
lengths internally, so it keeps every table alive even in a single-length
build (83,608 B against 13,180 B in an isolated link test).

**This gem opts itself into the FPU.** PicoRuby's R2P2 build config compiles gem
sources with `-mcpu=cortex-m33 -mthumb`, which emits `__aeabi_*` soft-float
calls — a dot-product loop compiles to zero FPU instructions. pico-sdk compiles
its own sources with `-march=armv8-m.main+fp+dsp -mfpu=fpv5-sp-d16
-mfloat-abi=softfp`, so only code built by CMake (`ports/rp2040/`) gets hardware
floating point. `mrbgem.rake` adds those flags for this gem's sources on
`pico2`/`pico2_w`. `softfp` shares a calling convention with `soft`, so the
objects still link against the rest of `libmruby.a`.

## Build

CMSIS-DSP is fetched into `lib/CMSIS-DSP` on first build. To use an existing
checkout, set `CMSIS_DSP_PATH`.

The same line works in a PicoRuby or a plain mruby `build_config`:

```ruby
conf.gem github: 'yujiteshima/picoruby-dsp', branch: 'main'
```

`branch:` is not optional: without it mruby clones `master`, and this
repository has none.

## License

MIT
