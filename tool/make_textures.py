"""Draws the tiling leather texture in assets/textures. Needs Pillow.

Run from the project root: python tool/make_textures.py
"""
import os
import random

from PIL import Image, ImageChops, ImageFilter

OUT = 'assets/textures'
random.seed(1893)


def noise(w, h, spread):
    """Seeded grey noise, so every run draws the same texture."""
    data = bytes(
        max(0, min(255, int(random.gauss(128, spread)))) for _ in range(w * h)
    )
    return Image.frombytes('L', (w, h), data)


def smooth(small, w, h):
    """Enlarges [small] to w x h so that its edges still meet."""
    sw, sh = small.size
    tiled = Image.new('L', (sw * 3, sh * 3))
    for x in range(3):
        for y in range(3):
            tiled.paste(small, (x * sw, y * sh))
    big = tiled.resize((w * 3, h * 3), Image.BICUBIC)
    return big.crop((w, h, w * 2, h * 2))


def leather(size=512):
    # Pebbled hide: soft bumps lit from the top left.
    bumps = Image.blend(
        smooth(noise(150, 150, 75), size, size),
        smooth(noise(40, 40, 60), size, size),
        0.35,
    )
    lit = ImageChops.subtract(
        bumps, ImageChops.offset(bumps, 2, 2), scale=1.6, offset=205,
    )
    worn = smooth(noise(7, 7, 55), size, size)
    return Image.blend(lit, worn.point(lambda v: 120 + v // 2), 0.3).filter(
        ImageFilter.GaussianBlur(0.4)
    )


os.makedirs(OUT, exist_ok=True)
leather().convert('RGB').save(f'{OUT}/leather.webp', quality=80, method=6)
for name in sorted(os.listdir(OUT)):
    print(name, os.path.getsize(f'{OUT}/{name}') // 1024, 'KB')
