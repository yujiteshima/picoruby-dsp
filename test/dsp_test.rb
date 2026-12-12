class DSPTest < Picotest::Test
  def test_buffer_roundtrip
    buf = DSP::Buffer.new(4)
    buf[0] = 1.5
    buf[3] = -2.0
    assert_equal 4, buf.size
    assert_in_delta 1.5, buf[0], 1e-6
    assert_in_delta(-2.0, buf[-1], 1e-6)
  end

  # The size is a uint32_t inside. Only where Integer is wider than that
  # can a larger one be asked for at all.
  def test_buffer_rejects_a_size_past_32_bits
    big = 2147483647
    big = (big + 1) * 2
    assert_raise(ArgumentError, RangeError, TypeError) { DSP::Buffer.new(big) }
    assert_raise(ArgumentError, RangeError, TypeError) { DSP::Buffer.new(4).xcorr(DSP::Buffer.new(4), big / 2) }
  end

  def test_buffer_index_error
    assert_raise(IndexError) do
      DSP::Buffer.new(2)[5]
    end
  end

  def test_from_array_and_argmax
    buf = DSP::Buffer.from_array([0.0, 1.0, 4.0, 2.0])
    assert_equal 2, buf.argmax
    assert_equal 3, buf.argmax(3)
    assert_in_delta 4.0, buf.max, 1e-6
  end

  def test_fft_rejects_bad_sizes
    assert_raise(ArgumentError) do
      DSP::FFT.new(1000)
    end
  end

  def test_fft_rejects_mismatched_buffer
    assert_raise(ArgumentError) do
      DSP::FFT.new(64).forward!(DSP::Buffer.new(32))
    end
  end

  def test_forward_bang_overwrites_input
    buf = sine(64, 8.0, 64.0)
    before = buf.to_a
    DSP::FFT.new(64).forward!(buf)
    assert_not_equal before, buf.to_a
  end

  def test_pipeline_peak
    fs = 8000.0
    buf = sine(256, 440.0, fs)
    f = DSP::FFT.new(256).forward!(buf.hann!).peak_frequency(sample_rate: fs)
    assert_in_delta 440.0, f, fs / 256
  end

  def test_magnitude_into_matches_magnitude
    spec = DSP::FFT.new(128).forward!(sine(128, 440.0, 8000.0).hann!)
    a = spec.magnitude
    out = DSP::Buffer.new(spec.bins)
    b = spec.magnitude_into(out)
    assert_equal out.object_id, b.object_id
    diff = 0.0
    i = 0
    while i < a.size
      d = a[i] - b[i]
      diff += (d < 0 ? -d : d)
      i += 1
    end
    assert_in_delta 0.0, diff, 1e-4
  end

  def test_magnitude_into_size_check
    spec = DSP::FFT.new(64).forward!(DSP::Buffer.new(64))
    assert_raise(ArgumentError) do
      spec.magnitude_into(DSP::Buffer.new(16))
    end
  end

  def test_peak_frequency_with_reused_mag
    fs = 8000.0
    fft = DSP::FFT.new(256)
    mag = DSP::Buffer.new(128)
    f1 = fft.forward!(sine(256, 440.0, fs).hann!).peak_frequency(sample_rate: fs, mag: mag)
    f2 = fft.forward!(sine(256, 1000.0, fs).hann!).peak_frequency(sample_rate: fs, mag: mag)
    assert_in_delta 440.0, f1, fs / 256
    assert_in_delta 1000.0, f2, fs / 256
  end

  def test_mean_and_remove_mean
    buf = DSP::Buffer.from_array([1.0, 2.0, 3.0, 6.0])
    assert_in_delta 3.0, buf.mean, 1e-6
    assert_equal buf.object_id, buf.remove_mean!.object_id
    assert_in_delta(-2.0, buf[0], 1e-6)
    assert_in_delta 3.0, buf[3], 1e-6
    assert_in_delta 0.0, buf.mean, 1e-6
  end

  def test_goertzel_matches_fft_bin
    fs = 8000.0
    mag = DSP::FFT.new(256).forward!(sine(256, 440.0, fs)).magnitude
    buf = sine(256, 440.0, fs)
    # Bins on both branches of the recurrence: below and above fs/4.
    [10, 14, 15, 100, 120].each do |k|
      g = buf.goertzel(k * fs / 256, sample_rate: fs)
      assert_in_delta mag[k], g, mag[k] * 1e-3 + 1e-3
    end
  end

  def test_goertzel_leaves_buffer_alone
    buf = sine(64, 8.0, 64.0)
    before = buf.to_a
    buf.goertzel(8.0, sample_rate: 64.0)
    assert_equal before, buf.to_a
  end

  def test_goertzel_rejects_frequency_past_nyquist
    assert_raise(ArgumentError) do
      DSP::Buffer.new(8).goertzel(5000, sample_rate: 8000)
    end
  end

  # The case Goertzel is here for: a tone far below one FFT bin's width.
  # 0.4985 Hz at 200 Hz over 2048 samples is 5.1 cycles; a bin is 0.098 Hz.
  def test_goertzel_peak_low_frequency
    fs = 200.0
    buf = sine(2048, 0.4985, fs, 50.0, 1000.0)
    f = buf.remove_mean!.hann!.goertzel_peak(0.2, 2.0, sample_rate: fs, steps: 90)
    assert_in_delta 0.4985, f, 0.001
  end

  def test_goertzel_peak_any_length
    fs = 200.0
    f = sine(1000, 0.7, fs).hann!.goertzel_peak(0.2, 2.0, sample_rate: fs, steps: 90)
    assert_in_delta 0.7, f, 0.002
  end

  def test_goertzel_peak_empty_range
    assert_nil DSP::Buffer.new(8).goertzel_peak(2.0, 1.0, sample_rate: 8.0)
  end

  def test_polyfit_parabola
    buf = DSP::Buffer.new(200)
    i = 0
    while i < 200
      buf[i] = 3.0 + 0.5 * i + 0.01 * i * i
      i += 1
    end
    c = buf.polyfit(2)
    assert_in_delta 3.0, c[0], 1e-3
    assert_in_delta 0.5, c[1], 1e-4
    assert_in_delta 0.01, c[2], 1e-6
    # x counts from `first`: the same curve seen from sample 50
    c = buf.polyfit(2, 50, 100)
    assert_in_delta 53.0, c[0], 1e-3
    assert_in_delta 1.5, c[1], 1e-4
    assert_in_delta 0.01, c[2], 1e-6
  end

  def test_polyfit_line
    c = DSP::Buffer.from_array([1.0, 3.0, 5.0, 7.0]).polyfit(1)
    assert_equal 2, c.size
    assert_in_delta 1.0, c[0], 1e-6
    assert_in_delta 2.0, c[1], 1e-6
  end

  def test_polyfit_rejects_bad_arguments
    buf = DSP::Buffer.new(8)
    assert_raise(ArgumentError) { buf.polyfit(3) }
    assert_raise(ArgumentError) { buf.polyfit(2, 0, 2) }
    assert_raise(IndexError) { buf.polyfit(1, 4, 8) }
  end

  def test_interp_between_samples
    buf = DSP::Buffer.from_array([0.0, 10.0, 20.0, 30.0])
    out = buf.interp(7, 0.0, 0.5)
    assert_equal 7, out.size
    i = 0
    while i < 7
      assert_in_delta 5.0 * i, out[i], 1e-5
      i += 1
    end
  end

  def test_interp_holds_the_ends
    out = DSP::Buffer.from_array([0.0, 10.0, 20.0, 30.0]).interp(4, -1.0, 2.0)
    assert_in_delta 0.0, out[0], 1e-6     # position -1: before the first sample
    assert_in_delta 10.0, out[1], 1e-6
    assert_in_delta 30.0, out[2], 1e-6
    assert_in_delta 30.0, out[3], 1e-6    # position 5: after the last
  end

  # Samples taken at uneven times, read back on an even grid.
  def test_interp_with_sample_times
    times = DSP::Buffer.from_array([0.0, 0.1, 0.3, 0.6])
    buf = DSP::Buffer.from_array([1.0, 1.2, 1.6, 2.2])    # 1 + 2t
    out = buf.interp(7, 0.0, 0.1, times)
    i = 0
    while i < 7
      assert_in_delta 1.0 + 0.2 * i, out[i], 1e-5
      i += 1
    end
  end

  def test_interp_with_sample_times_holds_the_ends
    times = DSP::Buffer.from_array([1.0, 2.0, 4.0])
    out = DSP::Buffer.from_array([10.0, 20.0, 40.0]).interp(6, 0.0, 1.0, times)
    expect = [10.0, 10.0, 20.0, 30.0, 40.0, 40.0]     # at 0, 1, 2, 3, 4, 5
    i = 0
    while i < 6
      assert_in_delta expect[i], out[i], 1e-5
      i += 1
    end
  end

  # A position exactly on a sample is that sample, whatever its neighbours
  # are: 1e8 + 1 * (1 - 1e8) is 0 in float32, and 0 * Infinity is NaN.
  def test_interp_on_a_sample_is_that_sample
    times = DSP::Buffer.from_array([0.0, 1.0, 2.0])
    buf = DSP::Buffer.from_array([100000000.0, 1.0, 5.0])
    assert_equal [100000000.0, 1.0, 5.0], buf.interp(3, 0.0, 1.0, times).to_a
    assert_equal [100000000.0, 1.0, 5.0], buf.interp(3, 0.0, 1.0).to_a

    times = DSP::Buffer.from_array([0.0, 1.0, 2.0, 3.0])
    buf = DSP::Buffer.from_array([1.0, 2.0, Float::INFINITY, 4.0])
    assert_equal [1.0, 2.0, Float::INFINITY, 4.0], buf.interp(4, 0.0, 1.0).to_a
    assert_equal [1.0, 2.0, Float::INFINITY, 4.0], buf.interp(4, 0.0, 1.0, times).to_a
  end

  def test_interp_into_fills_the_given_buffer
    buf = DSP::Buffer.from_array([0.0, 2.0])
    out = DSP::Buffer.new(3)
    assert_equal out.object_id, buf.interp_into(out, 0.0, 0.5).object_id
    assert_in_delta 1.0, out[1], 1e-6
    assert_in_delta 0.0, buf[0], 1e-6
    assert_in_delta 2.0, buf[1], 1e-6
  end

  # 3 Hz sampled at 30 Hz, brought to 200 Hz, against the sine itself. A
  # chord across a tenth of a cycle is at most 0.049 off the curve.
  def test_interp_changes_the_sample_rate
    out = sine(60, 3.0, 30.0).interp(380, 0.0, 30.0 / 200.0)
    worst = 0.0
    i = 0
    while i < 380
      d = out[i] - Math.sin(2 * Math::PI * 3.0 * i / 200.0)
      d = -d if d < 0
      worst = d if d > worst
      i += 1
    end
    assert_true worst < 0.05
  end

  def test_interp_rejects_bad_arguments
    buf = DSP::Buffer.from_array([0.0, 1.0, 2.0])
    out = DSP::Buffer.new(4)
    assert_raise(ArgumentError) { buf.interp_into(out, 0.0, 0.0) }
    assert_raise(ArgumentError) { buf.interp_into(out, 0.0, -1.0) }
    assert_raise(ArgumentError) { buf.interp_into(buf, 0.0, 1.0) }
    assert_raise(ArgumentError) { buf.interp_into(out, 0.0, 1.0, DSP::Buffer.new(2)) }
    backwards = DSP::Buffer.from_array([0.0, 2.0, 1.0])
    assert_raise(ArgumentError) { buf.interp_into(out, 0.0, 1.0, backwards) }
    assert_equal "sample times must be strictly increasing",
                 message_of { buf.interp_into(out, 0.0, 1.0, DSP::Buffer.from_array([0.0, 1.0, 1.0])) }
    # The output may be neither the samples nor their times.
    times = DSP::Buffer.from_array([0.0, 1.0, 2.0])
    assert_equal "the output buffer must not be one of the inputs",
                 message_of { buf.interp_into(times, 0.0, 1.0, times) }
    assert_equal "the output buffer must not be one of the inputs",
                 message_of { buf.interp_into(buf, 0.0, 1.0, times) }
    assert_raise(TypeError) { buf.interp_into([0.0], 0.0, 1.0) }
  end

  def test_xcorr_values
    a = DSP::Buffer.from_array([1.0, 2.0, 3.0])
    b = DSP::Buffer.from_array([0.0, 1.0, 0.5])
    r = a.xcorr(b, 2)
    assert_equal 5, r.size
    expect = [0.5, 2.0, 3.5, 3.0, 0.0]      # lags -2..2
    i = 0
    while i < 5
      assert_in_delta expect[i], r[i], 1e-6
      i += 1
    end
  end

  def test_xcorr_into_rejects_bad_buffers
    a = DSP::Buffer.new(9)
    b = DSP::Buffer.new(7)
    assert_equal "the correlation buffer must hold 2 * max_lag + 1 values",
                 message_of { a.xcorr_into(DSP::Buffer.new(4), b) }
    # Odd lengths, so that it is the overlap that is refused.
    assert_equal "the output buffer must not be one of the inputs",
                 message_of { a.xcorr_into(a, b) }
    assert_equal "the output buffer must not be one of the inputs",
                 message_of { a.xcorr_into(b, b) }
    assert_raise(TypeError) { a.xcorr_into(DSP::Buffer.new(3), nil) }
  end

  def test_lag_whole_samples
    a = bump(128, 47.0, 5.0)
    b = bump(128, 40.0, 5.0)
    assert_in_delta 7.0, a.lag(b, 20), 0.01
    assert_in_delta(-7.0, b.lag(a, 20), 0.01)
    assert_in_delta 0.0, a.lag(a, 20), 0.01
  end

  def test_lag_fraction_of_a_sample
    a = bump(256, 112.3, 8.0)
    b = bump(256, 100.0, 8.0)
    assert_in_delta 12.3, a.lag(b, 30), 0.05
  end

  def test_lag_with_reused_corr
    a = bump(128, 47.0, 5.0)
    b = bump(128, 40.0, 5.0)
    corr = DSP::Buffer.new(41)
    assert_in_delta 7.0, a.lag(b, 20, corr: corr), 0.01
    assert_equal 27, corr.argmax
    assert_raise(ArgumentError) { a.lag(b, 20, corr: DSP::Buffer.new(11)) }
  end

  # Nothing to correlate: every lag gives 0, and the first of them is no peak.
  def test_lag_is_nil_for_a_flat_series
    flat = DSP::Buffer.new(100)
    i = 0
    while i < 100
      flat[i] = 120.0
      i += 1
    end
    assert_nil flat.remove_mean!.lag(sine(100, 8.0, 200.0), 10)
    assert_nil DSP::Buffer.new(100).lag(DSP::Buffer.new(100), 10)
  end

  def test_lag_is_nil_when_a_sample_is_not_a_number
    s = sine(512, 8.0, 200.0)
    l = sine(512, 8.0, 200.0)
    assert_in_delta 0.0, s.lag(l, 10), 0.01
    s[300] = Float::NAN
    assert_nil s.lag(l, 10)
    s[300] = Float::INFINITY
    assert_nil s.lag(l, 10)
  end

  # A negative pulse 3 samples after a positive one: no lag at which the
  # two agree, so no correlation above zero.
  def test_lag_is_nil_when_nothing_correlates
    a = DSP::Buffer.new(32)
    b = DSP::Buffer.new(32)
    a[13] = -1.0
    b[10] = 1.0
    assert_nil a.lag(b, 8)
  end

  def test_lag_is_nil_when_the_lag_is_out_of_range
    a = bump(128, 55.0, 5.0)
    b = bump(128, 40.0, 5.0)
    assert_nil a.lag(b, 10)                   # 15 late: the slope ends at +10
    assert_nil b.lag(a, 10)
    assert_in_delta 15.0, a.lag(b, 16), 0.01
    assert_nil a.lag(a, 0)                    # one lag has no neighbours
  end

  # A series that falls where the other rises does not give its lag: at
  # 8 Hz and 200 Hz, inverted is the same as 12.5 samples away. Negated
  # first, it does.
  def test_lag_needs_both_series_to_move_the_same_way
    fs = 200.0
    l = sine(512, 8.0, fs)
    inverted = DSP::Buffer.new(512)
    upright = DSP::Buffer.new(512)
    i = 0
    while i < 512
      v = Math.sin(2 * Math::PI * 8.0 * (i - 4) / fs)
      inverted[i] = -v
      upright[i] = v
      i += 1
    end
    assert_in_delta 4.0, upright.lag(l, 10), 0.1
    d = inverted.lag(l, 10)
    assert_true d.nil? || (d - 4.0).abs > 5.0
  end

  # The use this is here for: one 8 Hz motion seen by a camera (about 30
  # frames a second, at uneven times, 20 ms late) and by a 200 Hz sensor.
  def test_align_camera_series_with_lidar_series
    fs = 200.0
    late = 0.020
    lidar = sine(512, 8.0, fs, 30.0, 400.0)
    times = DSP::Buffer.new(80)
    cam = DSP::Buffer.new(80)
    i = 0
    while i < 80
      t = i / 30.0 + 0.004 * (i % 3)
      times[i] = t
      cam[i] = 120.0 + 25.0 * Math.sin(2 * Math::PI * 8.0 * (t - late))
      i += 1
    end
    cam200 = cam.interp(512, 0.0, 1.0 / fs, times)
    d = cam200.remove_mean!.lag(lidar.remove_mean!, 10)
    assert_in_delta late * fs, d, 0.5

    fft = DSP::FFT.new(512)
    f_cam = fft.forward!(cam200.hann!).peak_frequency(sample_rate: fs)
    f_lidar = fft.forward!(lidar.hann!).peak_frequency(sample_rate: fs)
    assert_in_delta 8.0, f_lidar, 0.05
    assert_in_delta f_lidar, f_cam, 0.1
  end

  private

  def message_of
    yield
    "nothing raised"
  rescue ArgumentError => e
    e.message
  end

  # A single smooth pulse: unlike a sine, it has one lag at which it matches.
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

  def sine(n, freq, fs, amp = 1.0, offset = 0.0)
    buf = DSP::Buffer.new(n)
    i = 0
    while i < n
      buf[i] = offset + amp * Math.sin(2 * Math::PI * freq * i / fs)
      i += 1
    end
    buf
  end
end
