module DSP
  class Buffer
    def self.from_array(ary)
      buf = new(ary.size)
      buf.set_array(ary)
      buf
    end

    def each
      i = 0
      n = size
      while i < n
        yield self[i]
        i += 1
      end
      self
    end

    # #argmax is defined in C. Scanning a 512-bin spectrum from Ruby cost about
    # nine times the 1024-point FFT it was scanning, because the loop pays a
    # method dispatch per element while the FFT pays none.
    def max
      i = argmax
      i < 0 ? nil : self[i]
    end

    # Magnitude at one frequency, in the units Spectrum#magnitude uses for a
    # bin -- but freq need not sit on a bin, and no FFT table is involved.
    # The buffer is left as it was.
    def goertzel(freq, sample_rate:)
      goertzel_rad(2.0 * Math::PI * freq / sample_rate)
    end

    # Frequency of the strongest response between from and to (hertz),
    # found by evaluating #goertzel at steps + 1 evenly spaced candidates and
    # refining the best one against its neighbours. nil if the range is empty.
    #
    # What this buys over FFT#forward! + peak_frequency: the candidates are
    # as close together as you ask, where FFT bins are sample_rate / size
    # apart whatever you do; nothing is allocated; and the length is free --
    # any size, not only a power of two. What it costs: steps + 1 passes over
    # the buffer. Worth it for one slow tone in a short window; not for a
    # whole spectrum.
    #
    # Take the mean out first (#remove_mean!) and window (#hann!) as you
    # would before an FFT: a large offset leaks into every low candidate.
    def goertzel_peak(from, to, sample_rate:, steps: 64)
      return nil if steps < 2 || to <= from
      k = 2.0 * Math::PI / sample_rate
      w0 = from * k
      dw = (to - from) * k / steps
      best = -1
      bv = -1.0
      prev = 0.0     # magnitude one candidate back
      left = 0.0     # neighbours of the best candidate
      right = 0.0
      i = 0
      while i <= steps
        v = goertzel_rad(w0 + dw * i)
        if v > bv
          bv = v
          best = i
          left = prev
          right = -1.0
        elsif best == i - 1
          right = v
        end
        prev = v
        i += 1
      end
      return nil if best < 0

      delta = 0.0
      if best > 0 && right >= 0.0
        denom = left - 2.0 * bv + right
        delta = 0.5 * (left - right) / denom if denom.abs > 1e-20
      end
      (w0 + dw * (best + delta)) / k
    end
  end

  class Spectrum
    # Bin magnitudes as a fresh Buffer. Allocates #bins floats per call --
    # in a loop on the board, prefer #magnitude_into with a reused buffer
    # (per-call allocation outran the GC at N=2048 and died in NoMemoryError).
    def magnitude
      magnitude_into(Buffer.new(bins))
    end

    # Frequency of the strongest bin, refined by parabolic interpolation
    # against its two neighbours. That puts the estimate well inside one bin:
    # measured error is 0.03-0.5 Hz against a 7.8 Hz bin at fs=8 kHz, N=1024.
    # Pass mag: (a Buffer of #bins floats) to reuse it across windows and
    # keep the steady state allocation-free.
    def peak_frequency(sample_rate:, min_bin: 1, mag: nil)
      m = mag ? magnitude_into(mag) : magnitude
      n = size
      peak = m.argmax(min_bin)
      return nil if peak < 0

      delta = 0.0
      if peak > 0 && peak < m.size - 1
        a = m[peak - 1]
        b = m[peak]
        c = m[peak + 1]
        denom = a - 2.0 * b + c
        delta = 0.5 * (a - c) / denom if denom.abs > 1e-20
      end

      (peak + delta) * sample_rate.to_f / n.to_f
    end

    def bin_width(sample_rate:)
      sample_rate.to_f / size.to_f
    end
  end
end
