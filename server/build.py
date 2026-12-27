"""Собирает команду для сервера: одна вставка в терминал ставит или обновляет всё.

python3 server/build.py куда-положить.txt
"""

import base64
import gzip
import pathlib
import sys
import textwrap

here = pathlib.Path(__file__).parent
setup = (here / "setup.sh").read_text().replace("@@PUSH@@\n", (here / "push.mjs").read_text())
packed = base64.b64encode(gzip.compress(setup.encode(), 9, mtime=0)).decode()
pathlib.Path(sys.argv[1]).write_text(
    "mkdir -p /opt/family && cd /opt/family\n"
    "base64 -d <<'KONEC' | gunzip > setup.sh\n"
    + "\n".join(textwrap.wrap(packed, 76))
    + "\nKONEC\nbash setup.sh\n"
)
