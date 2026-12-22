"""Writes lib/core/utils/fold_table.dart: the plain letter under each accented one.

    python tool/make_fold_table.py

Dart has no Unicode decomposition of its own, and search must find "résumé" for "resume".
Latin, Greek and Cyrillic only: in other scripts a mark is part of the word.
"""
import os
import unicodedata

OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "lib", "core", "utils", "fold_table.dart")
RANGES = [(0x00C0, 0x024F), (0x0370, 0x052F), (0x1E00, 0x1FFF)]
ALONE = {"ø": "o", "đ": "d", "ð": "d", "ł": "l", "ħ": "h", "ı": "i", "ŧ": "t", "ς": "σ"}

pairs = dict(ALONE)
for lo, hi in RANGES:
    for c in range(lo, hi + 1):
        ch = chr(c)
        base = unicodedata.normalize("NFD", ch)[0]
        # Capitals are lowered before the table is asked.
        if base != ch and ch.lower() == ch and unicodedata.category(ch).startswith("L"):
            pairs[ch] = ALONE.get(base, base)

rows = sorted(pairs.items())


def text(chars):
    out = []
    for i in range(0, len(chars), 80):
        out.append("    '" + "".join("\\u%04X" % ord(c) if ord(c) > 0x7E else c for c in chars[i:i + 80]) + "'")
    return "\n".join(out)


with open(OUT, "w", encoding="utf-8", newline="\n") as f:
    f.write("// Written by tool/make_fold_table.py. Do not edit.\n\n")
    f.write("/// Each letter here is plain in [foldTo], at the same place.\n")
    f.write("const foldFrom =\n" + text([a for a, _ in rows]) + ";\n\n")
    f.write("const foldTo =\n" + text([b for _, b in rows]) + ";\n")
print(len(rows), "letters")
