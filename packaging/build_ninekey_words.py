#!/usr/bin/env python3
"""Build the word list of the nine-key Pinyin keyboard.

    python3 packaging/build_ninekey_words.py pinyin_simp.dict.yaml

The source is Rime's pinyin-simp (https://github.com/rime/rime-pinyin-simp,
Apache-2.0), itself made from Android's PinyinIME. The result is
plugin/kindleanki.koplugin/ninekey/words.txt, a text the keyboard searches as it
is, without reading it into tables first:

    digits <tab> word <tab> pinyin <tab> weight

sorted by digits (as bytes), then the most frequent word first. Many words begin
with the same few digits; for those a line whose digits end in "*" names the
most frequent longer words, so that the keyboard need not look at all of them.
"""

import argparse
from collections import defaultdict
from pathlib import Path

OUT = Path(__file__).resolve().parent.parent / "plugin" / "kindleanki.koplugin" / "ninekey" / "words.txt"
KEYS = {"2": "abc", "3": "def", "4": "ghi", "5": "jkl", "6": "mno", "7": "pqrs", "8": "tuv", "9": "wxyz"}
DIGIT = {letter: digit for digit, letters in KEYS.items() for letter in letters}
# lua searches up to this many lines itself.
FEW = 60
NAMED = 24


def read_words(text: str) -> dict[tuple[str, str], int]:
    words: dict[tuple[str, str], int] = {}
    for line in text.splitlines():
        parts = line.split("\t")
        if len(parts) != 3 or not parts[2].isdigit():
            continue
        word, pinyin, weight = parts[0], parts[1].replace("ü", "v"), int(parts[2])
        if not pinyin.replace(" ", "").isalpha() or not pinyin.isascii():
            continue
        words[word, pinyin] = max(weight, words.get((word, pinyin), 0))
    return words


def build(text: str) -> str:
    by_code = defaultdict(list)
    for (word, pinyin), weight in read_words(text).items():
        code = "".join(DIGIT[letter] for letter in pinyin if letter != " ")
        by_code[code].append((-weight, word, pinyin))
    longer = defaultdict(list)
    for code, entries in by_code.items():
        for end in range(1, len(code)):
            longer[code[:end]].extend(entries)
    for prefix, entries in longer.items():
        if len(entries) > FEW:
            by_code[prefix + "*"] = sorted(entries)[:NAMED]
    lines = []
    # The tab after the digits takes part in the order: "96", "96*", "962".
    for code in sorted(by_code, key=lambda code: code + "\t"):
        for weight, word, pinyin in sorted(by_code[code]):
            lines.append(f"{code}\t{word}\t{pinyin}\t{-weight}\n")
    return "".join(lines)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("source", type=Path)
    args = parser.parse_args()
    OUT.write_text(build(args.source.read_text(encoding="utf-8")), encoding="utf-8", newline="\n")
    print(f"{OUT}: {OUT.stat().st_size} bytes")


if __name__ == "__main__":
    main()
