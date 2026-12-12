# Interpolation and cross-correlation, in C and as the same loops in Ruby.
#
# Runs on plain mruby and on PicoRuby (POSIX or R2P2):
#
#   ./bin/mruby bench/align_bench.rb
#
# The sizes are the alignment step of a camera series (about 30 frames a
# second) against a 200 Hz series: N samples at 200 Hz, lags -100..100.

def now_ms; Time.now.to_f * 1000.0; end
def measure(label)
  reps = 1
  loop do
    t0 = now_ms
    reps.times { yield }
    dt = now_ms - t0
    if dt >= 200.0
      printf("  %-52s %9.4f ms   (x%d)\n", label, dt / reps, reps)
      return dt / reps
    end
    reps = reps < 8 ? reps * 8 : (reps * 200.0 / (dt < 0.01 ? 0.01 : dt)).to_i + 1
  end
end
# The same two operations as plain Ruby loops over the Buffer, for the ratio.
def ruby_interp(y, t, out, start, step)
  n = y.size; m = out.size; j = 0; k = 0
  while k < m
    p = start + step * k
    if p <= t[0] then out[k] = y[0]
    elsif p >= t[n - 1] then out[k] = y[n - 1]
    else
      j += 1 while t[j + 1] < p
      f = (p - t[j]) / (t[j + 1] - t[j])
      out[k] = y[j] + f * (y[j + 1] - y[j])
    end
    k += 1
  end
  out
end
def ruby_xcorr(a, b, out)
  ml = out.size / 2; na = a.size; nb = b.size; lag = -ml
  while lag <= ml
    lo = lag < 0 ? -lag : 0
    hi = na - lag < nb ? na - lag : nb
    s = 0.0; i = lo
    while i < hi
      s += a[i + lag] * b[i]
      i += 1
    end
    out[lag + ml] = s
    lag += 1
  end
  out
end
[512, 2048].each do |n|
  frames = n * 30 / 200 + 2
  times = DSP::Buffer.new(frames); cam = DSP::Buffer.new(frames); lidar = DSP::Buffer.new(n)
  frames.times { |i| t = i / 30.0 + 0.004 * (i % 3); times[i] = t; cam[i] = Math.sin(2 * Math::PI * 8.0 * t) }
  n.times { |i| lidar[i] = Math.sin(2 * Math::PI * 8.0 * i / 200.0) }
  out = DSP::Buffer.new(n); corr = DSP::Buffer.new(201)
  puts "N = #{n} at 200 Hz (#{frames} camera frames), lags -100..100"
  c1 = measure("interp_into, with times            [C]") { cam.interp_into(out, 0.0, 0.005, times) }
  measure("interp_into, even spacing          [C]") { cam.interp_into(out, 0.0, 0.15) }
  r1 = measure("the same interpolation as a Ruby loop") { ruby_interp(cam, times, out, 0.0, 0.005) }
  c2 = measure("xcorr_into, 201 lags               [C]") { out.xcorr_into(corr, lidar) }
  measure("lag (xcorr + argmax + refine)   [mixed]") { out.lag(lidar, 100, corr: corr) }
  r2 = measure("the same correlation as a Ruby loop") { ruby_xcorr(out, lidar, corr) }
  printf("  -> Ruby/C: interp %.0fx, xcorr %.0fx\n\n", r1 / c1, r2 / c2)
end
