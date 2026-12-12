# Assertion script that runs anywhere the gem loads -- POSIX picoruby, plain
# mruby, or the board over a serial console. Picotest coverage lives in
# ../test/dsp_test.rb; this is the same ground shaped as a plain script, because a
# script is what you can paste into irb on a device.

SAMPLE_RATE = 8000.0
N = 1024

$failures = 0

def check(cond, label)
  if cond
    puts "  PASS #{label}"
  else
    $failures += 1
    puts "  FAIL #{label}"
  end
end

def make_signal(freq, n, fs)
  a = []
  i = 0
  while i < n
    a << Math.sin(2 * Math::PI * freq * i / fs)
    i += 1
  end
  a
end

puts "== Buffer =="
b = DSP::Buffer.new(8)
b[0] = 1.5
b[3] = -2.25
b[-1] = 9.0
check b.size == 8, "size"
check b.max == 9.0, "max"
check b.argmax == 7, "argmax"
begin
  b[99]
  check false, "IndexError raised"
rescue IndexError
  check true, "IndexError raised"
end

puts "== FFT =="
begin
  DSP::FFT.new(1000)
  check false, "size 1000 rejected"
rescue ArgumentError
  check true, "size 1000 rejected"
end
fft = DSP::FFT.new(N)
check fft.size == N, "fft.size"

puts "== forward! is destructive (that is the contract) =="
buf = DSP::Buffer.from_array(make_signal(440.0, N, SAMPLE_RATE))
first = buf[1]
spec = fft.forward!(buf)
check buf[1] != first, "input overwritten by forward!"
check spec.size == N && spec.bins == N / 2, "spectrum shape"

puts "== pipeline: hann -> forward! -> peak =="
[50.0, 440.0, 1000.0, 1234.5, 3000.0].each do |f|
  buf = DSP::Buffer.from_array(make_signal(f, N, SAMPLE_RATE))
  got = fft.forward!(buf.hann!).peak_frequency(sample_rate: SAMPLE_RATE)
  err = (got - f).abs
  check err < SAMPLE_RATE / N, "#{f} Hz -> #{got.round(4)} (err #{err.round(4)})"
end

puts "== magnitude_into and mag: reuse =="
buf = DSP::Buffer.from_array(make_signal(440.0, N, SAMPLE_RATE))
spec = fft.forward!(buf.hann!)
a = spec.magnitude
out = DSP::Buffer.new(spec.bins)
spec.magnitude_into(out)
diff = 0.0
i = 0
while i < a.size
  d = a[i] - out[i]
  diff += (d < 0 ? -d : d)
  i += 1
end
check diff < 1e-4, "magnitude_into matches magnitude (sum diff #{diff})"
begin
  spec.magnitude_into(DSP::Buffer.new(3))
  check false, "size mismatch rejected"
rescue ArgumentError
  check true, "size mismatch rejected"
end

mag = DSP::Buffer.new(N / 2)
f1 = fft.forward!(DSP::Buffer.from_array(make_signal(440.0, N, SAMPLE_RATE)).hann!)
        .peak_frequency(sample_rate: SAMPLE_RATE, mag: mag)
f2 = fft.forward!(DSP::Buffer.from_array(make_signal(1000.0, N, SAMPLE_RATE)).hann!)
        .peak_frequency(sample_rate: SAMPLE_RATE, mag: mag)
check (f1 - 440.0).abs < SAMPLE_RATE / N, "peak with reused mag (440)"
check (f2 - 1000.0).abs < SAMPLE_RATE / N, "peak with reused mag (1000)"

puts "== mean / remove_mean! =="
b = DSP::Buffer.from_array([1.0, 2.0, 3.0, 6.0])
check((b.mean - 3.0).abs < 1e-6, "mean")
b.remove_mean!
check((b[0] + 2.0).abs < 1e-6 && b.mean.abs < 1e-6, "remove_mean! centres the series")

puts "== goertzel =="
buf = DSP::Buffer.from_array(make_signal(440.0, N, SAMPLE_RATE))
ref = fft.forward!(DSP::Buffer.from_array(make_signal(440.0, N, SAMPLE_RATE))).magnitude
[56, 57, 400].each do |k|
  g = buf.goertzel(k * SAMPLE_RATE / N, sample_rate: SAMPLE_RATE)
  check((g - ref[k]).abs < ref[k] * 1e-3 + 1e-3, "bin #{k}: goertzel #{g.round(3)} = fft #{ref[k].round(3)}")
end
begin
  buf.goertzel(SAMPLE_RATE, sample_rate: SAMPLE_RATE)
  check false, "frequency past Nyquist rejected"
rescue ArgumentError
  check true, "frequency past Nyquist rejected"
end

# A slow tone on a large offset: 0.4985 Hz (a 1 m pendulum) sampled at 200 Hz.
# An FFT bin is 0.098 Hz wide at this length; the scan steps 0.02 Hz.
slow = DSP::Buffer.new(2048)
i = 0
while i < 2048
  slow[i] = 1000.0 + 50.0 * Math.sin(2 * Math::PI * 0.4985 * i / 200.0)
  i += 1
end
got = slow.remove_mean!.hann!.goertzel_peak(0.2, 2.0, sample_rate: 200.0, steps: 90)
check((got - 0.4985).abs < 0.001, "goertzel_peak 0.4985 Hz -> #{got.round(5)}")

puts "== polyfit =="
par = DSP::Buffer.new(200)
i = 0
while i < 200
  par[i] = 3.0 + 0.5 * i + 0.01 * i * i
  i += 1
end
c = par.polyfit(2)
check((c[0] - 3.0).abs < 1e-3 && (c[1] - 0.5).abs < 1e-4 && (c[2] - 0.01).abs < 1e-6,
      "parabola recovered (#{c.map { |x| x.round(5) }.join(', ')})")
c = par.polyfit(2, 50, 100)
check((c[0] - 53.0).abs < 1e-3 && (c[1] - 1.5).abs < 1e-4, "x counts from first")
c = DSP::Buffer.from_array([1.0, 3.0, 5.0, 7.0]).polyfit(1)
check(c.size == 2 && (c[1] - 2.0).abs < 1e-6, "line slope")
begin
  par.polyfit(2, 0, 2)
  check false, "too few samples rejected"
rescue ArgumentError
  check true, "too few samples rejected"
end

puts "== interp =="
ramp = DSP::Buffer.from_array([0.0, 10.0, 20.0, 30.0])
o = ramp.interp(7, 0.0, 0.5)
check(o.size == 7 && (o[1] - 5.0).abs < 1e-5 && (o[5] - 25.0).abs < 1e-5, "halfway points")
o = ramp.interp(4, -1.0, 2.0)
check((o[0] - 0.0).abs < 1e-6 && (o[3] - 30.0).abs < 1e-6, "ends are held")
tm = DSP::Buffer.from_array([0.0, 0.1, 0.3, 0.6])
o = DSP::Buffer.from_array([1.0, 1.2, 1.6, 2.2]).interp(7, 0.0, 0.1, tm)
check((o[2] - 1.4).abs < 1e-5 && (o[5] - 2.0).abs < 1e-5, "uneven sample times")
begin
  ramp.interp_into(DSP::Buffer.new(4), 0.0, 1.0, DSP::Buffer.from_array([0.0, 2.0, 1.0, 3.0]))
  check false, "times going backwards rejected"
rescue ArgumentError => e
  check true, "times going backwards rejected (#{e.message})"
end
o = DSP::Buffer.from_array([100000000.0, 1.0, 5.0]).interp(3, 0.0, 1.0, DSP::Buffer.from_array([0.0, 1.0, 2.0]))
check(o[1] == 1.0, "a position on a sample is that sample (#{o.to_a.join(', ')})")
o = DSP::Buffer.from_array([1.0, 2.0, Float::INFINITY, 4.0]).interp(4, 0.0, 1.0)
check(o[1] == 2.0 && o[3] == 4.0, "and stays clear of an infinite neighbour (#{o.to_a.join(', ')})")
begin
  ramp.interp_into(ramp, 0.0, 1.0)
  check false, "interp into itself rejected"
rescue ArgumentError
  check true, "interp into itself rejected"
end

puts "== xcorr / lag =="
r = DSP::Buffer.from_array([1.0, 2.0, 3.0]).xcorr(DSP::Buffer.from_array([0.0, 1.0, 0.5]), 2)
check(r.size == 5 && (r[0] - 0.5).abs < 1e-6 && (r[2] - 3.5).abs < 1e-6 && (r[3] - 3.0).abs < 1e-6,
      "xcorr values (#{r.to_a.join(', ')})")
begin
  r.xcorr_into(DSP::Buffer.new(4), r)
  check false, "even lag count rejected"
rescue ArgumentError
  check true, "even lag count rejected"
end
begin
  r.xcorr_into(r, DSP::Buffer.new(3))
  check false, "xcorr into itself rejected"
rescue ArgumentError => e
  check e.message == "the output buffer must not be one of the inputs", "xcorr into itself rejected (#{e.message})"
end
big = 2147483647
big = (big + 1) * 2
begin
  DSP::Buffer.new(big)
  check false, "size past 32 bits rejected"
rescue ArgumentError, RangeError, TypeError => e
  check true, "size past 32 bits rejected (#{e.class}: #{e.message})"
end

def bump(n, centre, width)
  buf = DSP::Buffer.new(n)
  i = 0
  while i < n
    u = (i - centre) / width
    buf[i] = Math.exp(-0.5 * u * u)
    i += 1
  end
  buf
end
d = bump(128, 47.0, 5.0).lag(bump(128, 40.0, 5.0), 20)
check((d - 7.0).abs < 0.01, "lag of 7 samples -> #{d.round(4)}")
d = bump(128, 40.0, 5.0).lag(bump(128, 47.0, 5.0), 20)
check((d + 7.0).abs < 0.01, "and -7 the other way round -> #{d.round(4)}")
d = bump(256, 112.3, 8.0).lag(bump(256, 100.0, 8.0), 30)
check((d - 12.3).abs < 0.05, "lag of 12.3 samples -> #{d.round(4)}")
check bump(128, 55.0, 5.0).lag(bump(128, 40.0, 5.0), 10).nil?, "a lag of 15 with max_lag 10 is nil"
check DSP::Buffer.new(100).lag(bump(100, 40.0, 5.0), 10).nil?, "a flat series has no lag: nil"
nan = bump(128, 47.0, 5.0)
nan[60] = Float::NAN
check nan.lag(bump(128, 40.0, 5.0), 20).nil?, "a NaN sample gives nil"
neg = DSP::Buffer.new(32)
pos = DSP::Buffer.new(32)
neg[13] = -1.0
pos[10] = 1.0
check neg.lag(pos, 8).nil?, "nothing above zero gives nil"

# One 8 Hz motion seen by a camera (about 30 frames a second, at uneven
# times, 20 ms late) and by a 200 Hz sensor.
lidar = DSP::Buffer.new(512)
i = 0
while i < 512
  lidar[i] = 400.0 + 30.0 * Math.sin(2 * Math::PI * 8.0 * i / 200.0)
  i += 1
end
times = DSP::Buffer.new(80)
cam = DSP::Buffer.new(80)
i = 0
while i < 80
  t = i / 30.0 + 0.004 * (i % 3)
  times[i] = t
  cam[i] = 120.0 + 25.0 * Math.sin(2 * Math::PI * 8.0 * (t - 0.020))
  i += 1
end
cam200 = cam.interp(512, 0.0, 1.0 / 200.0, times)
d = cam200.remove_mean!.lag(lidar.remove_mean!, 10)
check((d - 4.0).abs < 0.5, "camera is 20 ms = 4 samples behind -> #{d.round(3)}")
fft512 = DSP::FFT.new(512)
f_cam = fft512.forward!(cam200.hann!).peak_frequency(sample_rate: 200.0)
f_lidar = fft512.forward!(lidar.hann!).peak_frequency(sample_rate: 200.0)
check((f_cam - f_lidar).abs < 0.1, "FFT peaks agree: camera #{f_cam.round(3)} Hz, lidar #{f_lidar.round(3)} Hz")

puts "== steady state survives GC churn =="
200.times do
  s = fft.forward!(DSP::Buffer.from_array(make_signal(440.0, N, SAMPLE_RATE)).hann!)
  s.peak_frequency(sample_rate: SAMPLE_RATE, mag: mag)
end
GC.start if Object.const_defined?(:GC)
check true, "200 iterations survived"

puts
if $failures == 0
  puts "ALL OK"
else
  puts "FAILURES: #{$failures}"
end
