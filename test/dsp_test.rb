class DSPTest < Picotest::Test
  def test_buffer_roundtrip
    buf = DSP::Buffer.new(4)
    buf[0] = 1.5
    buf[3] = -2.0
    assert_equal 4, buf.size
    assert_in_delta 1.5, buf[0], 1e-6
    assert_in_delta(-2.0, buf[-1], 1e-6)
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

  private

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
