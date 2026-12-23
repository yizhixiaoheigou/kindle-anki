#!/usr/bin/env python3
"""Rebuild new-format.apkg and old-format.apkg: one made-up deck exported by
Anki itself with and without "Support older Anki versions".

    python3 tests/fixtures/make_new_format.py     # needs the anki package

zstd_samples.json holds small outputs of the zstd tool that together run
every table and block type of the decoders.
"""

from pathlib import Path
import struct
import tempfile
import zlib

from anki.collection import Collection, DeckIdLimit, ExportAnkiPackageOptions

HERE = Path(__file__).resolve().parent


def png(width: int, height: int) -> bytes:
    def chunk(kind: bytes, data: bytes) -> bytes:
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))

    rows = (b"\0" + b"\x10\x80\xf0" * width) * height
    header = struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0)
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", header) + chunk(b"IDAT", zlib.compress(rows)) + chunk(b"IEND", b"")


def note_type(col: Collection, name: str, fields: list[str], templates: list[tuple[str, str]]) -> None:
    model = col.models.new(name)
    for field in fields:
        col.models.add_field(model, col.models.new_field(field))
    for index, (question, answer) in enumerate(templates):
        template = col.models.new_template(f"Card {index + 1}")
        template["qfmt"], template["afmt"] = question, answer
        col.models.add_template(model, template)
    col.models.add(model)


def main() -> None:
    with tempfile.TemporaryDirectory(prefix="kindle-anki-fixture-") as temp:
        col = Collection(str(Path(temp) / "collection.anki2"))
        col.media.write_data("图一.png", png(30, 20))
        col.media.write_data("b c.png", png(5, 7))
        col.media.write_data("sound.mp3", b"not really a sound" * 20)
        note_type(col, "选择题", ["题目", "A", "B", "C", "答案", "解析"], [("{{题目}}", "{{答案}}")])
        # Enough note types, with a long template, for the tables that hold
        # them to need several database pages.
        for index in range(45):
            note_type(
                col, f"类型 {index}", ["正面", "背面"] + [f"备注 {n} of {index}" for n in range(index % 8)],
                [("{{正面}}" + ("<p>长模板</p>" * 400 if index == 9 else ""), "{{背面}}"), ("{{背面}}", "{{正面}}")])
        first = col.decks.id("考试::第一章")
        second = col.decks.id("考试::第二章")

        def add(model: str, fields: list[str], deck: int = first, tags: tuple[str, ...] = ()) -> None:
            note = col.new_note(col.models.by_name(model))
            note.fields = fields
            note.tags = list(tags)
            col.add_note(note, deck)

        add("Basic", ['题 <b>1</b> <img src="图一.png">', "答 1 [sound:sound.mp3]"], tags=("重点", "ch1"))
        add("Basic (and reversed card)", ["front", 'back <img src="b%20c.png">'])
        add("Basic (type in the answer)", ["2 + 2", "4"])
        add("Cloze", ["首都是{{c1::北京}}，国家是{{c2::中国}}", "extra"], second)
        add("选择题", ["选一个", "甲", "乙", "丙", "B", "因为"], second)
        add("Basic", ["long " + "x y z " * 3000, "end"], second)
        for index in range(45):
            count = len(col.models.by_name(f"类型 {index}")["flds"])
            add(f"类型 {index}", [f"第 {index} 个的第 {n} 栏" for n in range(count)])
        for name, legacy in (("new-format.apkg", False), ("old-format.apkg", True)):
            col.export_anki_package(
                out_path=str(HERE / name),
                limit=DeckIdLimit(col.decks.id("考试")),
                options=ExportAnkiPackageOptions(with_media=True, legacy=legacy),
            )
        col.close()


if __name__ == "__main__":
    main()
