"""Собирает lib/emoji_data.dart: все эмодзи в принятом порядке и слова поиска.

Запуск: python3 tools/emoji_list.py emoji-test.txt ru.xml ruDerived.xml
Первый файл из unicode-org/unicodetools, остальные два из unicode-org/cldr
(common/annotations и common/annotationsDerived).
"""
import os
import re
import sys
import xml.etree.ElementTree as ET

HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
# Позже появились значки, которых нет на телефонах с iOS 16.4 и Android 13.
NEWEST = 15.0
TITLES = {
    "Smileys & Emotion": 0, "People & Body": 0, "Animals & Nature": 1,
    "Food & Drink": 2, "Activities": 3, "Travel & Places": 4, "Objects": 5,
    "Symbols": 6, "Flags": 7,
}
# Эти знаки есть и в шрифте текста, поэтому значком они не покажутся.
SKIP = set("©®™‼⁉")

words = {}
for path in sys.argv[2:]:
    for a in ET.parse(path).iter("annotation"):
        have = words.setdefault(a.get("cp"), [])
        new = (a.text or "").lower().replace("|", " ").split()
        have += [w for w in new if w not in have]

every, order = set(), []
group = None
for line in open(sys.argv[1], encoding="utf-8"):
    if line.startswith("# group:"):
        group = line.split(":", 1)[1].strip()
    m = re.match(r"([0-9A-F ]+?)\s*; fully-qualified\s*# (\S+) E([\d.]+) ", line)
    if not m or group not in TITLES or float(m[3]) > NEWEST:
        continue
    every.add(m[2])
    order.append((TITLES[group], m[2]))

TONE, MAN, WOMAN = "\U0001f3fd", "\u200d\u2642\ufe0f", "\u200d\u2640\ufe0f"


def toned(e):
    head, rest = e[0], e[1:]
    return head + TONE + (rest[1:] if rest.startswith("\ufe0f") else rest)


groups = [[] for _ in range(8)]
for n, e in order:
    if any(0x1F3FB <= ord(c) <= 0x1F3FF for c in e) or set(e) & SKIP or "\u20e3" in e:
        continue
    # Мужской и женский вид есть под долгим нажатием.
    if e.endswith((MAN, WOMAN)):
        continue
    mark = ("t" if toned(e) in every else "") + ("g" if e + WOMAN in every else "")
    bare = e.replace("\ufe0f", "")
    said = words.get(e) or words.get(bare) or []
    groups[n].append(f"{e}|{mark}|{' '.join(said)}")

with open(f"{HERE}/lib/emoji_data.dart", "w", encoding="utf-8") as f:
    f.write("// Собрано tools/emoji_list.py, руками не править.\n\n")
    f.write("/// Разделы; строка: эмодзи, пометки (t тон кожи, g мужчина и женщина), слова.\n")
    f.write("const emojiData = [\n")
    for g in groups:
        f.write("  r'''\n" + "\n".join(g) + "''',\n")
    f.write("];\n")
print([len(g) for g in groups], sum(" " not in x and x.endswith("|") for g in groups for x in g))
