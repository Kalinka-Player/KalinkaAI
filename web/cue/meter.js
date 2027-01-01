// One worker per meter subscription. PCM arrives in playback order, in
// pieces that need not line up with either the level windows or the FFT.
class Spectrum {
  constructor(rate) {
    const n = rate <= 48000 ? 4096 : rate <= 96000 ? 8192 : 16384;
    this.history = new Float64Array(n);
    this.head = 0;
    this.real = new Float64Array(n);
    this.imag = new Float64Array(n);
    this.cos = new Float64Array(n / 2);
    this.sin = new Float64Array(n / 2);
    this.hann = new Float64Array(n);
    this.reversed = new Uint16Array(n);
    for (let i = 0; i < n; i++) {
      const angle = 2 * Math.PI * i / n;
      if (i < n / 2) {
        this.cos[i] = Math.cos(angle);
        this.sin[i] = -Math.sin(angle);
      }
      this.hann[i] = 0.5 - 0.5 * Math.cos(angle);
      this.reversed[i] = (this.reversed[i >> 1] >> 1) | ((i & 1) * n / 2);
    }
    // Match the native renderer's third octaves, including narrow bass
    // bands between bins and silent bands above Nyquist.
    this.bands = Array.from({length: 31}, (_, index) => {
      const centre = 1000 * 2 ** ((index - 17) / 3) * n / rate;
      if (centre >= n / 2) return [0, 0];
      const lo = Math.max(1, Math.ceil(centre * 2 ** (-1 / 6)));
      const hi = Math.min(n / 2, Math.ceil(centre * 2 ** (1 / 6)));
      if (lo < hi) return [lo, hi];
      const nearest = Math.max(1, Math.min(n / 2 - 1, Math.round(centre)));
      return [nearest, nearest + 1];
    });
    this.latest = new Uint8Array(this.bands.length);
  }

  feed(sample) {
    this.history[this.head] = sample;
    this.head = (this.head + 1) % this.history.length;
  }

  analyse() {
    const {history, real, imag, cos, sin} = this;
    const n = history.length;
    // Radix-2 FFT, loading the Hann-windowed input in bit-reversed order.
    for (let i = 0; i < n; i++) {
      real[this.reversed[i]] = history[(this.head + i) % n] * this.hann[i];
    }
    imag.fill(0);
    for (let half = 1; half < n; half *= 2) {
      const stride = n / (2 * half);
      for (let base = 0; base < n; base += 2 * half) {
        for (let i = base, k = 0; i < base + half; i++, k += stride) {
          const j = i + half;
          const re = real[j] * cos[k] - imag[j] * sin[k];
          const im = real[j] * sin[k] + imag[j] * cos[k];
          real[j] = real[i] - re;
          imag[j] = imag[i] - im;
          real[i] += re;
          imag[i] += im;
        }
      }
    }
    // Power of a full-scale sine across the positive-frequency bins.
    const fullScale = n * n * 3 / 32;
    for (let b = 0; b < this.bands.length; b++) {
      const [lo, hi] = this.bands[b];
      let power = 0;
      for (let k = lo; k < hi; k++) power += real[k] ** 2 + imag[k] ** 2;
      const steps = Math.round(-20 * Math.log10(power / fullScale));
      this.latest[b] = Math.max(0, Math.min(255, steps));
    }
  }
}

class Meter {
  constructor(rate, spectrum) {
    this.rate = rate;
    this.frames = Math.floor(rate / 100);
    this.windowUs = Math.floor(this.frames * 1e6 / rate);
    this.spectrum = spectrum ? new Spectrum(rate) : null;
    this.windows = 0;
    this.clear();
  }

  clear() {
    this.count = 0;
    this.peakL = this.peakR = this.sumL = this.sumR = 0;
  }

  measure(left, right, batch) {
    for (let i = 0; i < left.length; i++) {
      // One invalid float would poison both the FFT and the display's springs.
      const l = Number.isFinite(left[i]) ? left[i] : 0;
      const r = Number.isFinite(right[i]) ? right[i] : 0;
      this.peakL = Math.max(this.peakL, Math.abs(l));
      this.peakR = Math.max(this.peakR, Math.abs(r));
      this.sumL += l * l;
      this.sumR += r * r;
      if (this.spectrum) this.spectrum.feed((l + r) / 2);
      if (++this.count < this.frames) continue;
      batch.peak.push(this.peakL, this.peakR);
      batch.rms.push(Math.sqrt(this.sumL / this.count), Math.sqrt(this.sumR / this.count));
      if (this.spectrum) {
        if (this.windows++ % 2 === 0) this.spectrum.analyse();
        batch.spectrum.push(...this.spectrum.latest);
      }
      this.clear();
    }
  }
}

let meter;
onmessage = ({data}) => {
  const batches = [];
  let batch;
  for (const {rate, left, right, reset, spectrum} of data) {
    if (reset || meter?.rate !== rate) meter = new Meter(rate, spectrum);
    if (batch?.windowUs !== meter.windowUs) {
      batch = {windowUs: meter.windowUs, peak: [], rms: [], spectrum: []};
      batches.push(batch);
    }
    meter.measure(left, right, batch);
  }
  postMessage(batches.filter(b => b.peak.length).map(b => ({
    windowUs: b.windowUs,
    peak: new Float32Array(b.peak),
    rms: new Float32Array(b.rms),
    spectrum: new Uint8Array(b.spectrum),
  })));
};
