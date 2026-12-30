"""The synthesized sound effects. SFX: name -> function that returns one sound."""
import numpy as np

from synthlib import (SR, adsr, expdecay, filt, lerp_curve, lowpass_sweep, midi, mix, noise, osc, reverb,
                      soft_clip, t_arr)


# ---- building blocks ----
def sweep(f0, f1, dur, shape="sine"):
    n = int(dur * SR)
    return osc(f0 * (f1 / f0) ** np.linspace(0, 1, n), shape)


def thump(dur=0.25, f0=140, f1=45, tau=0.07):
    return sweep(f0, f1, dur) * expdecay(int(dur * SR), tau)


def click(dur=0.01):
    return noise(dur) * expdecay(int(dur * SR), dur / 4)


def tone(f, dur, shape="sine", a=0.004, r=0.04, vol=1.0):
    return osc(f, shape, dur) * adsr(int(dur * SR), a, 0.02, 0.8, r) * vol


def whoosh():
    dur = 0.55
    y = lowpass_sweep(noise(dur), 400, 5000, 20)
    return y * np.sin(np.pi * np.linspace(0, 1, len(y))) ** 1.5 * 2.5


def bonk():
    n = int(0.45 * SR)
    f = np.full(n, 330.0) * (1 + 0.04 * np.exp(-np.arange(n) / SR / 0.02))
    a = osc(f) + 0.5 * osc(f * 2.76) + 0.3 * osc(f * 5.4)
    return soft_clip(mix((0, a * expdecay(n, 0.09) * 1.2), (0, click(0.01) * 0.8)), 1.3)


def thud():
    n = int(0.3 * SR)
    return soft_clip(mix((0, thump(0.3, 110, 38, 0.08) * 1.8), (0, filt(noise(0.3), hi=500) * expdecay(n, 0.04) * 0.8)), 1.2)


def boing():
    dur = 0.6
    n = int(dur * SR)
    t = t_arr(dur)
    f = 200 + 150 * np.exp(-t * 6) * np.sin(2 * np.pi * 14 * t * (1 - 0.5 * t))
    f = f * (1 + 1.2 * np.exp(-t * 5))
    return osc(f, "soft") * expdecay(n, 0.25) * 0.55


def coin():
    a = tone(1318, 0.08, "square", vol=0.3)
    b = tone(1760, 0.22, "square", vol=0.3)
    return filt(mix((0, a), (0.07, b)), hi=7000)


def ping(f):
    """A short metallic ring."""
    n = int(0.28 * SR)
    partials = ((1, 0.06, 1.0), (1.51, 0.04, 0.6), (2.32, 0.03, 0.4))   # pitch factor, decay in s, level
    return sum(osc(np.full(n, f * k)) * expdecay(n, tau) * level for k, tau, level in partials)


def coin_drop():
    return mix((0, ping(2350) * 0.7), (0.055, ping(3130)))


# ---- bodies ----
def slap():
    n = int(0.22 * SR)
    crack = filt(noise(0.22), lo=1500, hi=9000) * expdecay(n, 0.03)
    body = sweep(900, 180, 0.22) * expdecay(n, 0.04) * 0.6
    return soft_clip(crack * 1.4 + body, 1.5)


def yeet():
    dur = 0.7
    n = int(dur * SR)
    w = lowpass_sweep(noise(dur), 300, 6000, 24) * np.sin(np.pi * np.linspace(0, 1, n) ** 0.7) ** 1.5 * 2
    s = sweep(300, 1400, dur, "tri") * 0.18 * adsr(n, 0.02, 0.1, 0.6, 0.3)
    return mix((0, w), (0, s))


def slip():
    """Squeaky slide on a banana peel."""
    dur = 0.5
    n = int(dur * SR)
    f = lerp_curve([(0, 500), (0.3, 1500), (0.6, 900), (1, 2200)], n)
    s = osc(f, "square") * 0.35 + osc(f * 2) * 0.2
    return filt(s, hi=5000) * adsr(n, 0.01, 0.05, 0.8, 0.12)


def slidewhistle():
    dur = 0.9
    n = int(dur * SR)
    f = lerp_curve([(0, 1900), (0.1, 2100), (1, 260)], n)
    vib = 1 + 0.015 * np.sin(2 * np.pi * 7 * t_arr(dur))
    return osc(f * vib) * adsr(n, 0.01, 0.05, 0.9, 0.15) * 0.8


def slidewhistle_up():
    dur = 0.45
    n = int(dur * SR)
    return osc(lerp_curve([(0, 400), (1, 1800)], n)) * adsr(n, 0.01, 0.05, 0.9, 0.08) * 0.8


def dash():
    return whoosh()[:int(0.35 * SR)] * 0.9


def fight():
    return mix((0, thud() * 0.8), (0.12, slap() * 0.8), (0.3, bonk() * 0.5))


def ejected():
    return mix((0, whoosh() * 0.9), (0.4, boing() * 0.6))


def burp():
    dur = 0.55
    n = int(dur * SR)
    f = lerp_curve([(0, 110), (0.4, 80), (1, 55)], n) * (1 + 0.5 * np.sin(2 * np.pi * 28 * t_arr(dur)) * 0.3)
    return filt(osc(f, "saw"), hi=1200) * adsr(n, 0.02, 0.08, 0.7, 0.15) * 0.9


def yell():
    dur = 0.7
    n = int(dur * SR)
    f = lerp_curve([(0, 380), (0.3, 460), (1, 350)], n)
    return filt(osc(f, "saw"), lo=200, hi=2200) * adsr(n, 0.02, 0.05, 0.9, 0.2) * 0.8


# ---- things in the shop ----
def alarmchirp():
    beep = tone(3000, 0.08, "square", vol=0.3)
    gap = np.zeros(int(0.05 * SR))
    return filt(np.concatenate([beep, gap, beep, gap, beep]), hi=6000)


def alarm():
    parts = [(i * 0.2, tone(2800 if i % 2 == 0 else 2200, 0.17, "square", vol=0.3)) for i in range(6)]
    return filt(mix(*parts), hi=6000)


def siren():
    dur = 1.6
    n = int(dur * SR)
    lfo = np.sin(2 * np.pi * 1.4 * t_arr(dur) - np.pi / 2) * 0.5 + 0.5
    f = 500 + 450 * lfo
    s = osc(f, "saw") * 0.5 + osc(f * 1.5, "square") * 0.2
    return filt(s, hi=3500) * adsr(n, 0.02, 0.05, 0.9, 0.2) * 0.7


def honk():
    dur = 0.45
    n = int(dur * SR)
    a = osc(np.full(n, 420.0), "square") + osc(np.full(n, 530.0), "square") * 0.8
    return filt(a, hi=2500) * adsr(n, 0.01, 0.03, 0.9, 0.06) * 0.45


def squeak():
    dur = 0.22
    n = int(dur * SR)
    f = lerp_curve([(0, 1200), (0.4, 2400), (1, 1700)], n)
    return (osc(f) * 0.7 + osc(f * 2) * 0.2) * adsr(n, 0.005, 0.03, 0.8, 0.06)


def pickup():
    return mix((0, tone(660, 0.05, "tri", vol=0.5)), (0.04, tone(990, 0.07, "tri", vol=0.5)))


def drop():
    return mix((0, tone(520, 0.05, "tri", vol=0.5)), (0.04, tone(390, 0.08, "tri", vol=0.5)))


def mop():
    dur = 0.4
    n = int(dur * SR)
    return filt(noise(dur), lo=600, hi=3000) * np.sin(np.pi * np.linspace(0, 1, n)) * 0.8


def spray():
    dur = 0.6
    return filt(noise(dur), lo=2500, hi=9000) * adsr(int(dur * SR), 0.03, 0.05, 0.9, 0.1) * 0.7


def fire():
    dur = 1.0
    n = int(dur * SR)
    return lowpass_sweep(noise(dur), 300, 3000, 16) * np.sin(np.pi * np.linspace(0, 1, n) ** 0.6) * 1.8


def bin_():
    n = int(0.3 * SR)
    return mix((0, filt(noise(0.3), lo=800, hi=4000) * expdecay(n, 0.06)), (0, thump(0.3, 200, 80, 0.06) * 0.8))


# ---- moments ----
def turbo():
    dur = 0.8
    n = int(dur * SR)
    f = lerp_curve([(0, 200), (1, 900)], n)
    return (osc(f, "square") * 0.25 + lowpass_sweep(noise(dur), 500, 4000, 12) * 0.6) * adsr(n, 0.02, 0.1, 0.8, 0.2)


def boom():
    dur = 1.6
    n = int(dur * SR)
    b = osc(lerp_curve([(0, 90), (0.05, 55), (1, 35)], n)) * expdecay(n, 0.6)
    h = filt(noise(0.4), lo=60, hi=900) * expdecay(int(0.4 * SR), 0.06)
    h = np.concatenate([h, np.zeros(n - len(h))])
    return soft_clip(b * 2.2 + h, 1.4)


def scratch():
    dur = 0.45
    n = int(dur * SR)
    f = lerp_curve([(0, 300), (0.4, 1600), (0.5, 200), (1, 1200)], n)
    w = filt(osc(f, "saw") * 0.6 + noise(dur) * 0.5, lo=400, hi=6000)
    return w * adsr(n, 0.01, 0.05, 0.8, 0.06) * 0.8


def trombone():
    """Sad trombone: three short notes, then a long one that droops."""
    parts = []
    for off, d, f in [(0.0, 0.35, 233), (0.38, 0.35, 220), (0.76, 0.35, 208), (1.14, 1.0, 196)]:
        n = int(d * SR)
        fl = np.full(n, float(f))
        if off > 1.0:
            fl = fl * (1 - 0.06 * np.linspace(0, 1, n) ** 2) * (1 + 0.012 * np.sin(2 * np.pi * 5.5 * t_arr(d)))
        parts.append((off, filt(osc(fl, "saw"), hi=1500) * adsr(n, 0.04, 0.06, 0.85, 0.08) * 0.6))
    return mix(*parts)


def stinger():
    parts = [(0, tone(midi(67), 0.1, "square", vol=0.25)), (0.09, tone(midi(72), 0.1, "square", vol=0.25)),
             (0.18, tone(midi(76), 0.3, "square", vol=0.25))]
    return filt(mix(*parts), hi=5000)


def emote():
    return mix((0, tone(midi(79), 0.07, "tri", vol=0.4)), (0.07, tone(midi(83), 0.07, "tri", vol=0.4)),
               (0.14, tone(midi(86), 0.16, "tri", vol=0.4)))


def expansion():
    """A short fanfare with a handful of coins on top."""
    notes = [(0, 0.12, 72), (0.12, 0.12, 76), (0.24, 0.12, 79), (0.36, 0.7, 84)]
    horns = [(at, filt(tone(midi(m), d, "square", vol=0.22) + tone(midi(m) * 2, d, vol=0.15), hi=6000)) for at, d, m in notes]
    coins = [(0.7 + 0.09 * i, coin_drop() * 0.35) for i in range(6)]
    return reverb(mix(*horns, *coins), 0.2)


def goblinwin():
    notes = [60, 63, 66, 63, 60, 72]
    return reverb(mix(*[(i * 0.1, tone(midi(m), 0.25, "square", vol=0.2)) for i, m in enumerate(notes)]), 0.3)


# ---- buttons ----
def ui_tap():
    return tone(1200, 0.06, vol=0.5)


def ui_back():
    return mix((0, tone(800, 0.05, vol=0.5)), (0.05, tone(600, 0.07, vol=0.5)))


def ui_buy():
    return mix((0, coin()[:int(0.3 * SR)] * 0.7), (0.1, tone(1568, 0.25, vol=0.4)))


def ui_error():
    return filt(mix((0, tone(180, 0.12, "square", vol=0.3)), (0.14, tone(150, 0.2, "square", vol=0.3))), hi=1200)


def ui_join():
    return mix((0, tone(midi(72), 0.08, "tri", vol=0.5)), (0.08, tone(midi(79), 0.18, "tri", vol=0.5)))


def ui_start():
    return reverb(mix((0, tone(midi(60), 0.12, "square", vol=0.2)), (0.1, tone(midi(67), 0.12, "square", vol=0.2)),
                      (0.2, tone(midi(72), 0.4, "square", vol=0.25))), 0.2)


SFX = {
    "slap": slap, "yeet": yeet, "slip": slip, "slidewhistle": slidewhistle, "slidewhistleup": slidewhistle_up,
    "dash": dash, "fight": fight, "ejected": ejected, "burp": burp, "yell": yell,
    "alarmchirp": alarmchirp, "alarm": alarm, "siren": siren, "honk": honk, "squeak": squeak, "pickup": pickup,
    "drop": drop, "mop": mop, "spray": spray, "fire": fire, "bin": bin_,
    "turbo": turbo, "boom": boom, "scratch": scratch, "trombone": trombone, "stinger": stinger, "emote": emote,
    "goblinwin": goblinwin, "coin": coin_drop, "boing": boing, "expansion": expansion,
    "ui_tap": ui_tap, "ui_back": ui_back, "ui_buy": ui_buy, "ui_error": ui_error, "ui_join": ui_join,
    "ui_start": ui_start,
}
