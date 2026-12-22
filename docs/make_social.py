"""Renders docs/images/social-preview.png (1280x640), used as the repository's social preview
and as the Open Graph image of the project page. Run from the repository root:

    swift docs/icon/generate-icon.swift /tmp/cs-icon && python3 docs/make_social.py /tmp/cs-icon/mark-1024.png
"""
import random
import sys
from PIL import Image, ImageDraw, ImageFont

W, H = 1280, 640
FONT = "/System/Library/Fonts/SFNS.ttf"


def font(size, weight):
    f = ImageFont.truetype(FONT, size)
    try:
        f.set_variation_by_name(weight)
    except Exception:
        pass
    return f


def night_sky():
    top, bottom = (0x1B, 0x2A, 0x55), (0x05, 0x07, 0x0F)      # the sky in the app icon
    img = Image.new("RGB", (W, H))
    px = img.load()
    for y in range(H):
        for x in range(W):
            t = min(1.0, max(0.0, (0.75 * y / H + 0.25 * x / W)))
            px[x, y] = tuple(round(a + (b - a) * t) for a, b in zip(top, bottom))
    d, r = ImageDraw.Draw(img), random.Random(7)
    for _ in range(60):
        x, y, v = r.uniform(0, W), r.uniform(0, H), r.randint(90, 160)
        if x > 480 and 140 < y < 550:      # not behind the text
            continue
        d.ellipse([x - 1, y - 1, x + 1, y + 1], fill=(v, v, v + 20))
    return img


img = night_sky()
icon = Image.open(sys.argv[1]).convert("RGBA").resize((500, 500), Image.LANCZOS)
img.paste(icon, (10, 70), icon)

d = ImageDraw.Draw(img)
x = 500
d.text((x, 150), "ChargeSurf", font=font(92, "Bold"), fill=(255, 255, 255))
d.text((x, 268), "Free battery charge limiter", font=font(44, "Semibold"), fill=(255, 255, 255))
d.text((x, 322), "for MacBooks on macOS 27", font=font(44, "Semibold"), fill=(255, 255, 255))
muted = (196, 208, 232)
for i, line in enumerate(["60-80% range, held on adapter power",
                          "Heat protection, menu bar app",
                          "Open source (GPL-2.0)"]):
    d.text((x, 410 + i * 42), line, font=font(30, "Regular"), fill=muted)

out = "docs/images/social-preview.png"
img.save(out, optimize=True)
print("wrote", out)
