"""Собирает шрифт с объёмными эмодзи Fluent (Microsoft, MIT) из картинок WebP.

Запуск: python3 tools/emoji.py ПАПКА_С_WEBP
"""
import io
import os
import sys

from fontTools import ttLib
from fontTools.feaLib.builder import addOpenTypeFeaturesFromString
from fontTools.fontBuilder import FontBuilder
from fontTools.pens.ttGlyphPen import TTGlyphPen
from fontTools.ttLib import newTable
from fontTools.ttLib.tables.sbixGlyph import Glyph
from fontTools.ttLib.tables.sbixStrike import Strike
import imagequant
from PIL import Image

HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SIDE, PPEM, UPEM = 144, 120, 1000
WIDE = round(UPEM * SIDE / PPEM)
DROP = -230
TONES = {f"1f3f{x}" for x in "bcdef"}

src = sys.argv[1]
seqs = {}
for f in sorted(os.listdir(src)):
    parts = f[:-5].split("-")
    if TONES & set(parts) or f.startswith(("0023", "002a", "003")):
        continue
    codes = [int(p, 16) for p in parts if p]
    if max(codes) > 0x10FFFF:  # флаги областей записаны слитно
        continue
    if codes[0] < 0x2000 and codes[0] not in (0xA9, 0xAE):
        continue
    key = tuple(c for c in codes if c != 0xFE0F)
    seqs.setdefault(key, (codes, f))

order, cmap, glyphs, pics, rules = [".notdef", "vs16", "zwj"], {0xFE0F: "vs16", 0x200D: "zwj"}, {}, {}, []


def box(w, h, y):
    pen = TTGlyphPen(None)
    if w:
        pen.moveTo((0, y)); pen.lineTo((0, y + h)); pen.lineTo((w, y + h)); pen.lineTo((w, y)); pen.closePath()
    return pen.glyph()


def name(c):
    n = f"u{c:X}"
    if c not in cmap:
        cmap[c] = n
        order.append(n)
    return cmap[c]


for g in order:
    glyphs[g] = box(0, 0, 0)
for key, (codes, f) in seqs.items():
    im = Image.open(f"{src}/{f}").convert("RGBA").resize((SIDE, SIDE), Image.LANCZOS)
    out = io.BytesIO()
    imagequant.quantize_pil_image(im, dithering_level=0.9, max_colors=256).save(out, "PNG", optimize=True)
    if len(key) == 1:
        g = name(key[0])
    else:
        g = "l_" + "_".join(f"{c:X}" for c in key)
        order.append(g)
        rules.append((codes, g))
    pics[g] = out.getvalue()
    if len(key) == 1:
        rules.append(([key[0], 0xFE0F], g))
parts = {c for codes, _ in rules for c in codes}
for c in parts:
    name(c)
for g in order:
    glyphs.setdefault(g, box(WIDE, WIDE, DROP) if g in pics else box(0, 0, 0))

fb = FontBuilder(UPEM, isTTF=True)
fb.setupGlyphOrder(order)
fb.setupCharacterMap(cmap)
fb.setupGlyf(glyphs)
fb.setupHorizontalMetrics({g: (WIDE if g in pics else 0, 0) for g in order})
fb.setupHorizontalHeader(ascent=950, descent=-250)
fb.setupNameTable({"familyName": "SvoiEmoji", "styleName": "Regular"})
fb.setupOS2(sTypoAscender=950, sTypoDescender=-250, usWinAscent=950, usWinDescent=250)
fb.setupPost()
font = fb.font

# Самые длинные сочетания раньше коротких.
lines = set()
for codes, g in rules:
    lines.add((len(codes), " ".join(name(c) for c in codes), g))
    bare = [c for c in codes if c != 0xFE0F]
    if len(bare) > 1:
        lines.add((len(bare), " ".join(name(c) for c in bare), g))
fea = "feature ccmp {\n" + "\n".join(f"  sub {a} by {g};" for _, a, g in sorted(lines, reverse=True)) + "\n} ccmp;\n"
addOpenTypeFeaturesFromString(font, fea)

sbix = newTable("sbix")
sbix.version, sbix.flags, sbix.numStrikes = 1, 1, 1
strike = Strike(ppem=PPEM, resolution=72)
for g in order:
    strike.glyphs[g] = (
        Glyph(glyphName=g, graphicType="png ", imageData=pics[g], originOffsetX=0, originOffsetY=0)
        if g in pics
        else Glyph(glyphName=g)
    )
sbix.strikes = {PPEM: strike}
font["sbix"] = sbix
path = f"{HERE}/assets/fonts/SvoiEmoji.ttf"
font.save(path)
print(len(pics), "эмодзи,", os.path.getsize(path) // 1024, "КБ")
