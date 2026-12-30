"""Small numpy synth helpers for the game's sounds. Every sound is a mono float array at SR samples per second."""
import wave

import numpy as np

SR = 44100
RNG = np.random.default_rng(1234)


def t_arr(dur):
    return np.arange(int(dur * SR)) / SR


def lerp_curve(points, n):
    """points: [(position 0..1, value)] -> array of n values, straight lines in between."""
    xs = [p[0] for p in points]
    ys = [p[1] for p in points]
    return np.interp(np.linspace(0, 1, n), xs, ys)


def osc(freq, shape="sine", dur=None):
    """freq: a number (then dur is needed) or an array with the frequency in Hz of every sample."""
    if np.isscalar(freq):
        freq = np.full(int(dur * SR), float(freq))
    ph = np.cumsum(freq) / SR
    if shape == "square":
        return np.sign(np.sin(2 * np.pi * ph))
    if shape == "saw":
        return 2 * (ph % 1.0) - 1
    if shape == "tri":
        return 2 * np.abs(2 * (ph % 1.0) - 1) - 1
    if shape == "soft":  # sine plus a little of the 2nd and 3rd harmonic
        return np.sin(2 * np.pi * ph) + 0.4 * np.sin(4 * np.pi * ph) + 0.15 * np.sin(6 * np.pi * ph)
    return np.sin(2 * np.pi * ph)


def noise(dur):
    return RNG.uniform(-1, 1, int(dur * SR))


def adsr(n, a=0.005, d=0.05, s=0.7, r=0.05):
    """Attack, decay, sustain, release envelope with n samples (a, d, r in seconds, s is a level)."""
    a_n, d_n, r_n = int(a * SR), int(d * SR), int(r * SR)
    a_n = max(1, min(a_n, n))
    out = np.ones(n) * s
    out[:a_n] = np.linspace(0, 1, a_n)
    d_end = min(n, a_n + d_n)
    if d_end > a_n:
        out[a_n:d_end] = np.linspace(1, s, d_end - a_n)
    r_n = min(r_n, n)
    if r_n > 0:
        out[n - r_n:] *= np.linspace(1, 0, r_n)
    return out


def expdecay(n, tau):
    return np.exp(-np.arange(n) / SR / tau)


def filt(x, lo=None, hi=None):
    """High-pass at lo and low-pass at hi, done in the frequency domain (fine for short sounds)."""
    n = len(x)
    X = np.fft.rfft(x)
    f = np.fft.rfftfreq(n, 1 / SR)
    mask = np.ones_like(f)
    if lo:
        mask *= 1 / (1 + (lo / np.maximum(f, 1e-3)) ** 4)
    if hi:
        mask *= 1 / (1 + (f / hi) ** 4)
    return np.fft.irfft(X * mask, n)


def lowpass_sweep(x, f0, f1, blocks=24):
    """Low-pass whose cutoff moves from f0 to f1: a crossfade between filtered copies."""
    n = len(x)
    out = np.zeros(n)
    edges = np.linspace(0, n, blocks + 1).astype(int)
    for i in range(blocks):
        fc = f0 * (f1 / f0) ** (i / max(1, blocks - 1))
        y = filt(x, hi=fc)
        w = np.zeros(n)
        w[edges[i]:edges[i + 1]] = 1
        k = max(1, (edges[1] - edges[0]) // 2)
        w = np.convolve(w, np.hanning(k * 2 + 1) / np.hanning(k * 2 + 1).sum(), mode="same")
        out += y * w
    return out


def mix(*parts):
    """parts: (start time in seconds, sound), ..."""
    n = max(len(p[1]) + int(p[0] * SR) for p in parts)
    out = np.zeros(n)
    for off, x in parts:
        o = int(off * SR)
        out[o:o + len(x)] += x
    return out


def soft_clip(x, g=1.0):
    return np.tanh(x * g)


def midi(n):
    """Frequency in Hz of a MIDI note number."""
    return 440.0 * 2 ** ((n - 69) / 12)


def reverb(x, wet=0.25, size=0.12):
    taps = [(0.029, 0.5), (0.043, 0.4), (0.067, 0.32), (0.089, 0.25), (size, 0.2)]
    n = len(x) + int(0.4 * SR)
    out = np.zeros(n)
    out[:len(x)] += x
    for d, g in taps:
        o = int(d * SR)
        out[o:o + len(x)] += x * g * wet * 2
    return out


def write_wav(path, x):
    data = (np.clip(x, -1, 1) * 32767).astype("<i2")
    with wave.open(path, "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(SR)
        w.writeframes(data.tobytes())


def peak_norm(x, db=-1.0):
    p = np.max(np.abs(x)) + 1e-9
    return x * (10 ** (db / 20) / p)
