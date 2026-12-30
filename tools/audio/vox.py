"""Gibberish voices: short babble syllables for each kind of character. VOX[voice] -> list of 12 sounds.

A syllable is a sawtooth at the voice's pitch, shaped by two vowel formants, with a short noise burst as the consonant.
"""
import numpy as np

from synthlib import RNG, SR, adsr, expdecay, filt, osc, t_arr

SYLLABLES = 12

# first and second formant in Hz
VOWELS = [(800, 1200), (500, 1900), (300, 2300), (500, 900), (350, 700), (650, 1100), (420, 2000), (700, 1500)]

# voice: (seed, pitch in Hz, formant scale, pitch bend, syllable length range in s, buzz mix, consonant level)
VOICES = {
    "normal": (649, 175, 1.0, 0.10, (0.09, 0.16), 0.0, 0.5),
    "complainer": (529, 270, 1.12, 0.22, (0.07, 0.13), 0.25, 0.7),
    "gym": (333, 82, 0.8, 0.06, (0.11, 0.2), 0.0, 0.3),
    "goblin": (635, 430, 1.25, 0.28, (0.05, 0.1), 0.35, 0.8),
    "inspector": (983, 125, 0.95, 0.0, (0.1, 0.14), 0.0, 0.2),
    # low pitch, short barks, mostly falling, hard consonants
    "manager": (731, 118, 0.88, 0.34, (0.06, 0.12), 0.18, 1.0),
}


def formant_shape(x, fs, bw=0.18):
    n = len(x)
    X = np.fft.rfft(x)
    f = np.fft.rfftfreq(n, 1 / SR)
    env = np.zeros_like(f)
    for i, fc in enumerate(fs):
        w = fc * bw + 60
        env += (1.0 / (i + 1)) * np.exp(-0.5 * ((f - fc) / w) ** 2)
    env += 0.03
    return np.fft.irfft(X * env, n)


def syllable(voice, idx):
    seed, f0, fscale, bend, (d0, d1), buzz, cons = VOICES[voice]
    r = np.random.default_rng(seed * 131 + idx * 7919)
    dur = r.uniform(d0, d1)
    n = int(dur * SR)
    v = VOWELS[idx % len(VOWELS)]
    # the pitch goes up or down over the syllable
    direction = r.choice([-1, 1])
    if voice == "manager":
        direction = -1 if r.random() < 0.8 else 1
    base = f0 * r.uniform(0.92, 1.1)
    f = base * (1 + direction * bend * np.linspace(-0.5, 0.5, n))
    f = f * (1 + 0.012 * np.sin(2 * np.pi * 6 * t_arr(dur)))
    src = osc(f, "saw")
    if buzz:
        src = src + buzz * osc(f * 2.01, "square")
    y = formant_shape(src, [v[0] * fscale, v[1] * fscale])
    y = y / (np.max(np.abs(y)) + 1e-9)
    y = y * adsr(n, 0.012, 0.03, 0.8, 0.03)
    # consonant burst
    cn = int(r.uniform(0.012, 0.03) * SR)
    burst = filt(RNG.uniform(-1, 1, cn), lo=r.choice([800, 2500, 4500]), hi=8000) * expdecay(cn, 0.008) * cons
    y[:cn] += burst[:n]
    return y * 0.9


VOX = {v: [syllable(v, i) for i in range(SYLLABLES)] for v in VOICES}
