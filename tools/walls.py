"""Фоны чата из картинок art/walls: варианты цвета для светлой и тёмной темы."""
import os
import numpy as np
from PIL import Image, ImageFilter

HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = f"{HERE}/assets/walls"
SIZE = (1080, 1920)
NOISE = np.random.default_rng(1).normal(0, 1.1, SIZE[::-1])


def shift(name, hue=0, sat=1.0, soft=2):
    im = Image.open(f"{HERE}/art/walls/{name}.png").convert("RGB")
    im = im.resize(SIZE, Image.LANCZOS)
    if soft:  # убирает квадратики сжатия на плавных переходах
        im = im.filter(ImageFilter.GaussianBlur(soft))
    h, s, v = im.convert("HSV").split()
    h = h.point(lambda x: int(x + hue / 360 * 256) % 256)
    s = s.point(lambda x: min(255, int(x * sat)))
    return Image.merge("HSV", (h, s, v)).convert("RGB")


def tint(name, hue, spread=.22, sat=1.0):
    """Собирает все цвета картинки вокруг одного: без случайных лимонных пятен."""
    h, s, v = shift(name).convert("HSV").split()
    a = np.asarray(h, np.float32) / 256 * 2 * np.pi
    off = (a - 4.45 + np.pi) % (2 * np.pi) - np.pi
    h = ((hue / 360 + off * spread / (2 * np.pi)) % 1 * 256).astype(np.uint8)
    s = s.point(lambda x: min(255, int(x * sat)))
    return Image.merge("HSV", (Image.fromarray(h), s, v)).convert("RGB")


def night(im):
    """Тёмная пара светлой картинки: рельеф остаётся, поле гаснет."""
    grey = np.asarray(im.convert("L"), np.float32) / 255
    lo, hi = np.percentile(grey, (1, 99))
    t = np.clip((grey - lo) / (hi - lo), 0, 1)
    edge = np.abs(np.asarray(im.filter(ImageFilter.GaussianBlur(14)).convert("L"), np.float32) / 255 - grey)
    k = np.clip(.10 + .55 * (1 - t) ** 1.2 * .45 + edge * 3.2, 0, 1)[..., None]
    a, b = np.array([9, 12, 20], np.float32), np.array([96, 150, 178], np.float32)
    return Image.fromarray(np.clip(a + (b - a) * k, 0, 255).astype(np.uint8))


def save(im, name):
    a = np.asarray(im, np.int16) + np.round(NOISE).astype(np.int16)[..., None]
    Image.fromarray(np.clip(a, 0, 255).astype(np.uint8)).save(f"{OUT}/{name}.webp", quality=84, method=6)


os.makedirs(OUT, exist_ok=True)
glass = shift("glass", soft=0)
for name, im in {
    "silk": shift("silk"),
    "silk_dark": shift("aurora"),
    "glass": glass,
    "glass_dark": night(glass),
    "mint": tint("silk", 172),
    "mint_dark": shift("aurora", hue=-45, sat=.9),
    "rose": tint("silk", 344),
    "rose_dark": shift("aurora", hue=95, sat=.85),
    "pearl": shift("silk", sat=.28),
    "pearl_dark": shift("aurora", sat=.3),
}.items():
    save(im, name)
