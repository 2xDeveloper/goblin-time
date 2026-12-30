"""Writes the synthesized sounds of the game (AAC, mono) into App/Audio/Sounds.

    pip install numpy
    python tools/audio/build.py              all effects (sfx.py) and voices (vox.py)
    python tools/audio/build.py slap boom    only these effects

Needs ffmpeg on the PATH. The music and the recorded effects in that folder are not made here, see CREDITS.md.
"""
import os
import subprocess
import sys
import tempfile

import numpy as np

import sfx
import vox
from synthlib import SR, peak_norm, write_wav

OUT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "..", "App", "Audio", "Sounds"))


def trim(x, db=-55):
    """Cuts silence off both ends and fades the last 10 ms."""
    loud = np.where(np.abs(x) > 10 ** (db / 20) * (np.max(np.abs(x)) + 1e-9))[0]
    if len(loud) == 0:
        return x
    y = x[max(0, loud[0] - 50):min(len(x), loud[-1] + 200)].copy()
    k = min(len(y) // 4, int(0.01 * SR))
    if k > 0:
        y[-k:] *= np.linspace(1, 0, k)
    return y


def ffmpeg(*args):
    r = subprocess.run(["ffmpeg", "-hide_banner", "-y", *args], capture_output=True, text=True)
    if r.returncode != 0:
        sys.exit("ffmpeg failed: " + r.stderr)
    return r.stderr


def peak_db(path):
    for line in ffmpeg("-i", path, "-af", "volumedetect", "-f", "null", "-").splitlines():
        if "max_volume" in line:
            return float(line.split("max_volume:")[1].split("dB")[0])
    return -1.0


def encode(x, name, bitrate, tmp):
    """AAC can overshoot, so turn the sound down until the decoded peak is under -0.9 dB."""
    wav = os.path.join(tmp, name + ".wav")
    out = os.path.join(OUT, name + ".m4a")
    write_wav(wav, x)
    gain = 0.0
    for _ in range(4):
        ffmpeg("-i", wav, "-af", f"volume={gain}dB", "-ac", "1", "-ar", str(SR), "-c:a", "aac", "-b:a", bitrate, out)
        peak = peak_db(out)
        if peak <= -0.9:
            return
        gain -= peak + 1.2


def main():
    only = sys.argv[1:]
    unknown = [n for n in only if n not in sfx.SFX]
    if unknown:
        sys.exit("no such effect: " + ", ".join(unknown))
    os.makedirs(OUT, exist_ok=True)
    with tempfile.TemporaryDirectory() as tmp:
        for name in only or sfx.SFX:
            encode(peak_norm(trim(sfx.SFX[name]()), -2.8), "sfx_" + name, "80k", tmp)
        if not only:
            for voice, syllables in vox.VOX.items():
                for i, x in enumerate(syllables):
                    encode(peak_norm(trim(x), -1.5), f"vox_{voice}_{i}", "64k", tmp)
    print("done:", OUT)


if __name__ == "__main__":
    main()
