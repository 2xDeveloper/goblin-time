"""Draws the app icon, a goblin eating a pizza slice: 1024x1024 RGB, no transparency.

    pip install pillow
    python tools/icon.py
"""
import os

from PIL import Image, ImageDraw

SIZE = 1024
S = 2  # drawn at twice the size, then scaled down for smooth edges
ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
OUT = os.path.join(ROOT, "App", "Assets.xcassets", "AppIcon.appiconset", "icon-1024.png")

INK = (30, 14, 50)
GREEN = (126, 217, 87)
GREEN_DARK = (84, 170, 60)
WHITE = (255, 255, 255)
LINE = 26


def scaled(points):
    return [(x * S, y * S) for x, y in points]


def gradient(c0, c1):
    """Diagonal gradient from the top left to the bottom right."""
    w = SIZE * S
    img = Image.new("RGB", (w, w))
    px = img.load()
    for y in range(w):
        for x in range(w):
            t = (x + y) / (2 * w - 2)
            px[x, y] = tuple(int(c0[i] + (c1[i] - c0[i]) * t) for i in range(3))
    return img


def main():
    img = gradient((96, 28, 170), (255, 80, 170))
    d = ImageDraw.Draw(img)

    def poly(points, fill, line=LINE):
        p = scaled(points)
        d.polygon(p, fill=fill)
        d.line(p + [p[0]], fill=INK, width=line * S, joint="curve")

    def ellipse(cx, cy, rx, ry, fill, line=LINE):
        box = scaled([(cx - rx, cy - ry), (cx + rx, cy + ry)])
        if line:
            d.ellipse(box, fill=fill, outline=INK, width=line * S)
        else:
            d.ellipse(box, fill=fill)

    # dots in the background
    for x, y, r in [(120, 150, 26), (900, 130, 18), (950, 520, 22), (90, 800, 20), (880, 900, 30)]:
        ellipse(x, y, r, r, (255, 220, 120), line=0)

    # ears, then the head in front of them
    poly([(250, 470), (30, 330), (60, 420), (20, 520), (250, 640)], GREEN_DARK)
    poly([(774, 470), (994, 330), (964, 420), (1004, 520), (774, 640)], GREEN_DARK)
    ellipse(512, 580, 310, 285, GREEN)

    # small chef hat
    for cx, cy, r in [(430, 250, 85), (545, 215, 100), (650, 255, 80)]:
        ellipse(cx, cy, r, r, WHITE)
    poly([(410, 300), (690, 300), (672, 372), (428, 372)], WHITE)
    d.rectangle(scaled([(410, 345), (690, 372)]), fill=(230, 230, 245))

    # eyebrows and eyes (different sizes, both looking at the pizza)
    d.line(scaled([(290, 395), (440, 430)]), fill=INK, width=34 * S)
    d.line(scaled([(740, 360), (590, 420)]), fill=INK, width=34 * S)
    ellipse(390, 485, 92, 92, WHITE)
    ellipse(630, 470, 112, 112, WHITE)
    ellipse(425, 540, 38, 38, INK, line=0)
    ellipse(595, 540, 46, 46, INK, line=0)
    ellipse(438, 528, 12, 12, WHITE, line=0)
    ellipse(610, 526, 14, 14, WHITE, line=0)

    # cheeks and nostrils
    for cx in (270, 760):
        ellipse(cx, 648, 50, 28, (255, 140, 150), line=0)
    d.ellipse(scaled([(480, 600), (505, 628)]), fill=GREEN_DARK)
    d.ellipse(scaled([(532, 600), (557, 628)]), fill=GREEN_DARK)

    # mouth with the pizza slice: tip inside, crust below the chin
    ellipse(512, 715, 215, 105, (90, 20, 50))
    poly([(512, 660), (332, 975), (692, 975)], (255, 196, 60))
    d.rounded_rectangle(scaled([(318, 940), (706, 1005)]), radius=34 * S, fill=(214, 140, 60), outline=INK, width=LINE * S)
    for cx, cy, r in [(512, 790, 40), (440, 880, 36), (588, 870, 38)]:
        ellipse(cx, cy, r, r, (214, 52, 52), line=14)
    d.ellipse(scaled([(485, 930), (535, 1010)]), fill=(255, 196, 60))  # cheese drip

    # teeth
    for x0, x1 in [(350, 420), (430, 500), (524, 594), (604, 674)]:
        poly([(x0, 630), (x1, 630), ((x0 + x1) / 2, 725)], WHITE, line=12)
    poly([(380, 795), (420, 795), (400, 735)], WHITE, line=10)

    os.makedirs(os.path.dirname(OUT), exist_ok=True)
    img.resize((SIZE, SIZE), Image.LANCZOS).save(OUT)
    print("saved", OUT)


if __name__ == "__main__":
    main()
