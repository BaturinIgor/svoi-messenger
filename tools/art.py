"""Готовит картинки из art/ для приложения: режет листы стикеров 3x3 с зелёного
фона, ужимает фоны, собирает значок. Нужны Pillow, numpy, scipy.
Запуск из корня: python3 tools/art.py
"""
import os
import numpy as np
from PIL import Image, ImageDraw, ImageFont
from scipy import ndimage as nd

SIZE = 480
CAPTIONS = {'cringe': [
    'Ты просто космос!', 'С добрым утром!', 'Пятница, танцуем!',
    'Обнял, приподнял', 'Без фильтров', 'На стиле',
    'Сам себе подарок', 'Это я красивый', 'За нас, красивых!']}


def cut(path):
    rgb = np.asarray(Image.open(path).convert('RGB')).astype(np.int16)
    green = rgb[..., 1] - np.maximum(rgb[..., 0], rgb[..., 2])
    back = green > 100
    near = nd.binary_dilation(back, iterations=4)
    # Зелёное внутри рисунка (стебель розы) не трогаем, чистим только край.
    alpha = np.where(near, np.clip(1 - green / 200, 0, 1), 1.)
    alpha[back] = 0
    out = rgb.copy()
    limit = np.maximum(rgb[..., 0], rgb[..., 2])
    out[..., 1] = np.where(near, np.minimum(rgb[..., 1], limit), rgb[..., 1])
    labels, count = nd.label(alpha > .1)
    h, w = labels.shape
    sizes = np.bincount(labels.ravel())[1:]
    centers = nd.center_of_mass(labels > 0, labels, range(1, count + 1))
    owner = np.full(count + 1, -1)
    for n, (area, (y, x)) in enumerate(zip(sizes, centers), 1):
        if area >= 40:
            owner[n] = int(y * 3 / h) * 3 + int(x * 3 / w)
    cells = owner[labels]
    for mask in (cells == n for n in range(9)):
        ys, xs = np.where(mask)
        box = np.s_[ys.min():ys.max() + 1, xs.min():xs.max() + 1]
        a = (alpha * mask)[box] * 255
        yield Image.fromarray(np.dstack([out[box], a]).astype(np.uint8), 'RGBA')


def sheet(name, art_name=None, first=1):
    os.makedirs(f'assets/stickers/{name}', exist_ok=True)
    texts = CAPTIONS.get(name)
    for n, art in enumerate(cut(f'art/{art_name or name}.png'), first):
        room = SIZE - 74 if texts else SIZE
        k = min(SIZE / art.width, room / art.height)
        art = art.resize((round(art.width * k), round(art.height * k)), Image.LANCZOS)
        canvas = Image.new('RGBA', (SIZE, SIZE))
        canvas.alpha_composite(art, ((SIZE - art.width) // 2, (room - art.height) // 2))
        if texts:
            size = 64
            while True:
                font = ImageFont.truetype('assets/fonts/GolosText.ttf', size)
                font.set_variation_by_axes([700])
                if font.getlength(texts[n - 1]) <= SIZE - 28:
                    break
                size -= 1
            ImageDraw.Draw(canvas).text(
                (SIZE / 2, SIZE - 46), texts[n - 1], font=font, anchor='mm',
                fill='#1B2A8F', stroke_width=7, stroke_fill='white')
        canvas.save(f'assets/stickers/{name}/{n}.webp', quality=88, method=4)


for name in ('cute', 'funny', 'cringe', 'dogs', 'cats', 'dino', 'hamster'):
    sheet(name)
sheet('glossy', 'glossy-1')
sheet('glossy', 'glossy-2', 10)
for name in ('welcome', 'wall-light', 'wall-dark'):
    Image.open(f'art/{name}.png').convert('RGB').save(
        f'assets/images/{name}.webp', quality=90, method=6)

icon = Image.open('art/icon.png').convert('RGB').resize((1024, 1024), Image.LANCZOS)
icon.save('assets/icon/icon.png')
# Android обрезает значок кругом: домик уменьшаем, края растворяем в фоне.
base = Image.new('RGB', (1024, 1024), tuple(int(v) for v in np.asarray(icon)[8, 512]))
small = icon.resize((880, 880), Image.LANCZOS)
yy, xx = np.mgrid[0:880, 0:880]
edge = np.minimum.reduce([xx, yy, 879 - xx, 879 - yy]) / 90
base.paste(small, (72, 72), Image.fromarray((np.clip(edge, 0, 1) * 255).astype(np.uint8)))
base.save('assets/icon/foreground.png')
print('#%02X%02X%02X' % base.getpixel((2, 2)))
