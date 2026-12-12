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

    # This series read at count evenly spaced positions, start, start + step,
    # ..., by linear interpolation, as a fresh Buffer. Without times the
    # positions count samples of this buffer: interp(n, 0.0, 30.0 / 200)
    # takes a 30 Hz series to 200 Hz. With times -- a Buffer holding when
    # each sample was taken, strictly increasing -- start and step are in
    # the unit of the times, which is what a camera with uneven frame times
    # needs. Positions before the first sample or after the last take the
    # end value. #interp_into(out, start, step, times) fills a buffer you
    # keep instead.
    def interp(count, start, step, times = nil)
      interp_into(Buffer.new(count), start, step, times)
    end

    # Cross-correlation with other at lags -max_lag..max_lag, as a fresh
    # Buffer of 2 * max_lag + 1 values: element k is the sum of
    # self[i + lag] * other[i] at lag = k - max_lag. Not normalised.
    # #xcorr_into(out, other) fills a buffer you keep instead.
    def xcorr(other, max_lag)
      xcorr_into(Buffer.new(2 * max_lag + 1), other)
    end

    # How many samples this series is behind other: positive when the same
    # shape shows up later here than there, negative when earlier. It is the
    # lag at which #xcorr peaks, refined against the two neighbouring lags,
    # so it is a Float and resolves a fraction of a sample. Both series must
    # be on the same time base (see #interp) and are searched no further
    # than max_lag apart.
    #
    # nil when the correlation has no peak to report: the largest value is
    # at -max_lag or max_lag (the lag is out of range, or there is nothing
    # but a slope), it is not positive (a flat series, or two that never
    # move together), or a NaN or an infinity among the samples reached it.
    # So max_lag has to be larger than the lag you expect, not equal to it.
    #
    # Three things the correlation cannot do for you:
    # - Take the mean out of both first (#remove_mean!): two series riding
    #   on offsets correlate best wherever they overlap most, which is lag 0.
    # - Both must move the same way. If one falls where the other rises,
    #   negate one first: this looks for the largest positive correlation,
    #   and for a periodic signal an inverted series looks exactly like one
    #   shifted by half a period, so the answer would be half a period off.
    # - A periodic signal repeats its peak every period, so keep max_lag
    #   under half a period, or expect the nearest repeat. The window should
    #   also hold several periods: with one or two, the shrinking overlap
    #   pulls the answer toward 0.
    #
    # Pass corr: (a Buffer of 2 * max_lag + 1 floats) to reuse it across
    # windows.
    def lag(other, max_lag, corr: nil)
      c = corr || Buffer.new(2 * max_lag + 1)
      if c.size != 2 * max_lag + 1
        raise ArgumentError, "corr must hold 2 * max_lag + 1 values"
      end
      xcorr_into(c, other)
      peak = c.argmax
      return nil if peak < 1 || peak > c.size - 2
      l = c[peak - 1]
      m = c[peak]
      r = c[peak + 1]
      # x - x is 0.0 for a finite x, and NaN for a NaN or an infinity.
      return nil unless m > 0.0 && l - l == 0.0 && m - m == 0.0 && r - r == 0.0
      delta = 0.0
      denom = l - 2.0 * m + r
      delta = 0.5 * (l - r) / denom if denom.abs > 1e-20
      peak - max_lag + delta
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
