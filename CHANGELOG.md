# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [0.2.0] - 2026-12-19

First tagged release, covering everything added since the initial v0.1 commit.

### Added

- Linear interpolation: `DSP::Buffer#interp(count, start, step, times = nil)` and `#interp_into(out, start, step, times = nil)` for evenly spaced samples or strictly increasing sample times, holding values past either end (`f7ba09b`, `16608aa`).
- Cross-correlation and lag estimation: `DSP::Buffer#xcorr(other, max_lag)`, `#xcorr_into(out, other)`, and `#lag(other, max_lag, corr: nil)` with parabolic peak refinement (`f7ba09b`, `16608aa`).
- Standalone C alignment core in `src/dsp_align.c` / `include/dsp_align.h` with no mruby or CMSIS-DSP headers, returning status codes and messages, with 32-bit inner loop indices in `DSP_xcorr` (`f7ba09b`, `16608aa`).
- `bench/align_bench.rb` and tests for interpolation, cross-correlation, overlap checks, and `#lag` edge cases (`f7ba09b`, `16608aa`).
- Goertzel evaluation and band scan: `DSP::Buffer#goertzel(freq, sample_rate:)`, `#goertzel_rad(omega)`, and `#goertzel_peak(from, to, sample_rate:, steps: 64)` using Reinsch's form for float32 accuracy near 0 and Nyquist (`77e11c0`).
- Mean and offset removal: `DSP::Buffer#mean` and `#remove_mean!`, accumulated in `double` (`77e11c0`).
- Least-squares polynomial fit: `DSP::Buffer#polyfit(degree, first = 0, count = rest)` for degree 1 or 2, fitted in `double` on centred `x` (`77e11c0`).
- `DSP::Spectrum#magnitude_into(buffer)` and the `mag:` keyword on `DSP::Spectrum#peak_frequency` to reuse a caller-owned buffer across windows (`67a839a`).
- `sig/dsp.rbs`, Picotest suite (`test/dsp_test.rb`), and host smoke test (`hosttest/smoke.rb`, `hosttest/run.sh`) (`67a839a`).
- Portable C build support via `__GNUC_PYTHON__` on targets without CMSIS Core headers (Linux hosts, Xtensa ESP32-S3, RISC-V ESP32-C3; compile-tested on `xtensa-esp-elf` and `riscv32-esp-elf`) (`7a50aaf`).

### Changed

- **Breaking:** Renamed `DSP::FFT#forward` to `DSP::FFT#forward!` to reflect that CMSIS-DSP's `arm_rfft_fast_f32` overwrites its input buffer (`67a839a`).

### Fixed

- `DSP::Buffer#lag` returns `nil` when there is no peak to report (largest correlation at `-max_lag` or `max_lag`, non-positive peak, or NaN/infinity reaching the peak) (`16608aa`).
- `DSP_interp_linear` returns the exact sample value when a position falls directly on a sample, avoiding float32 blending error and NaN from infinite neighbours (`16608aa`).
- `DSP::Buffer.new` rejects sizes above `UINT32_MAX` instead of truncating `size` after allocation (`16608aa`).
- `README.md` build snippet pins `branch: 'main'` (`77e11c0`).

## [0.1.0] - 2026-08-09

Initial untagged implementation (`420fba9`).

### Added

- `DSP::Buffer` (`.new`, `.from_array`, `#[]`, `#[]=`, `#size`, `#to_a`, `#set_array`, `#each`, `#hann!`, `#argmax`, `#max`), `DSP::FFT` (`.new`, `#size`, `#forward`), and `DSP::Spectrum` (`#size`, `#bins`, `#magnitude`, `#peak_frequency`, `#bin_width`).
- CMSIS-DSP `v1.17.0` real FFT backend (fetched at build time), size-specific init dispatch with `PICORUBY_DSP_FFT_MIN` / `PICORUBY_DSP_FFT_MAX`, and explicit RP2350 FPU flags on `pico2` / `pico2_w`.
- RP2350 benchmark and heap-fragmentation notes in `README.md` (`e5038b1`, `43dd1ac`).
