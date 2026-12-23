#!/usr/bin/env python3
"""Read the collection database inside an Anki ``.apkg``.

Portions derived from FoloToy AI Passport tools/anki_importer.py
(MIT License, Copyright (c) 2026 FoloToy).
"""

from __future__ import annotations

from html.parser import HTMLParser
import json
from pathlib import Path
import re
import sqlite3
import tempfile
from typing import Any, Iterator
import zipfile

from kindle_zstd import ZstdError, decompress as zstd_decompress


class AnkiImportError(ValueError):
    """Raised when an .apkg cannot be read by the Kindle importer."""


class NoImportableCardsError(AnkiImportError):
    """Raised when every card was skipped; ``report`` says why."""

    def __init__(self, message: str, report: dict[str, Any]) -> None:
        super().__init__(message)
        self.report = report


MAX_ZIP_ENTRY_BYTES = 512 * 1024 * 1024


def read_checked(archive: zipfile.ZipFile, name: str) -> bytes:
    """Read a zip entry with a decompressed-size guard against zip bombs."""
    info = archive.getinfo(name)
    if info.file_size > MAX_ZIP_ENTRY_BYTES:
        raise AnkiImportError(f"zip entry {name!r} is too large to read")
    return archive.read(name)


class _TextExtractor(HTMLParser):
    """Turn the safe, text-only part of Anki's HTML into readable card text."""

    BLOCK_TAGS = {
        "address",
        "article",
        "aside",
        "blockquote",
        "div",
        "dl",
        "fieldset",
        "footer",
        "form",
        "h1",
        "h2",
        "h3",
        "h4",
        "h5",
        "h6",
        "header",
        "hr",
        "li",
        "main",
        "nav",
        "ol",
        "p",
        "pre",
        "section",
        "table",
        "td",
        "th",
        "tr",
        "ul",
    }

    def __init__(self) -> None:
        super().__init__(convert_charrefs=True)
        self.parts: list[str] = []
        # Open lists as [ordered, items so far], and cells in the current row.
        self.lists: list[list[int]] = []
        self.cells = 0

    def _open(self, tag: str) -> None:
        # A table row stays on one line with " | " between cells; list items
        # get "• " or their number.
        if tag in ("td", "th"):
            # The row (or the table) already started a line.
            self.parts.append(" | " if self.cells else "")
            self.cells += 1
        elif tag == "tr":
            self.cells = 0
            self.parts.append("\n")
        elif tag in ("ul", "ol"):
            self.lists.append([int(tag == "ol"), 0])
            self.parts.append("\n")
        elif tag == "li":
            marker = "• "
            if self.lists:
                self.lists[-1][1] += 1
                if self.lists[-1][0]:
                    marker = f"{self.lists[-1][1]}. "
            self.parts.append("\n" + marker)
        elif tag == "br" or tag in self.BLOCK_TAGS:
            self.parts.append("\n")

    def handle_starttag(self, tag: str, attrs: list[tuple[str, str | None]]) -> None:
        del attrs
        self._open(tag)

    def handle_startendtag(
        self, tag: str, attrs: list[tuple[str, str | None]]
    ) -> None:
        del attrs
        self._open(tag)

    def handle_endtag(self, tag: str) -> None:
        if tag in ("td", "th", "tr", "li"):
            return
        if tag in ("ul", "ol") and self.lists:
            self.lists.pop()
        if tag in self.BLOCK_TAGS:
            self.parts.append("\n")

    def handle_data(self, data: str) -> None:
        self.parts.append(data)


_UNSUPPORTED_MARKUP = re.compile(
    r"<\s*(?:script|style|math|canvas)\b|\{\{\s*cloze\s*:|\{\{\s*c\d+\s*::",
    re.IGNORECASE,
)


def html_to_text(value: str) -> str:
    """Convert common Anki formatting while keeping the result device-friendly."""

    parser = _TextExtractor()
    parser.feed(value)
    parser.close()
    text = "".join(parser.parts).replace("\r\n", "\n").replace("\r", "\n")
    lines = [" ".join(line.split()) for line in text.split("\n")]
    compact: list[str] = []
    for line in lines:
        if line or (compact and compact[-1]):
            compact.append(line)
    return "\n".join(compact).strip()


def _deck_name(decks: dict[str, Any], deck_id: int) -> str | None:
    raw_deck = decks.get(str(deck_id))
    if not raw_deck:
        return None
    name = raw_deck.get("name")
    return str(name) if name else None


def _parse_tags(raw_tags: str) -> list[str]:
    return [tag for tag in str(raw_tags or "").split() if tag]


def _extract_field(fields: list[str], index: int) -> str:
    return fields[index] if 0 <= index < len(fields) else ""


def _card_text(value: str) -> tuple[str | None, str | None]:
    """Plain text for a field. Images are extracted separately; cloze is skipped."""

    if _UNSUPPORTED_MARKUP.search(value):
        return None, "unsupported_markup"
    return html_to_text(value), None


def _is_compressed_export(names: set[str]) -> bool:
    """Anki's default export: everything zstd-compressed, the cards in
    collection.anki21b, and collection.anki2 only a placeholder note asking to
    update Anki. With "Support older Anki versions" none of this applies."""

    return "collection.anki21b" in names and "collection.anki21" not in names


def read_export_file(archive: zipfile.ZipFile, name: str) -> bytes:
    """Read the collection, the media list or a media file, uncompressed."""

    data = read_checked(archive, name)
    if not _is_compressed_export(set(archive.namelist())):
        return data
    try:
        return zstd_decompress(data, MAX_ZIP_ENTRY_BYTES)
    except ZstdError as exc:
        raise AnkiImportError(f"cannot decompress {name}: {exc}") from exc


def _message_fields(data: bytes) -> Iterator[tuple[int, Any]]:
    """(number, value) of each field in a protobuf message: an int for a
    varint, bytes for text and nested messages."""

    offset = 0

    def varint() -> int:
        nonlocal offset
        value = shift = 0
        while True:
            if offset >= len(data) or shift > 63:
                raise AnkiImportError("damaged message in the Anki export")
            byte = data[offset]
            offset += 1
            value |= (byte & 0x7F) << shift
            shift += 7
            if byte < 0x80:
                return value

    while offset < len(data):
        tag = varint()
        kind = tag & 7
        if kind == 0:
            yield tag >> 3, varint()
            continue
        if kind == 2:
            size = varint()
        elif kind in (1, 5):
            size = 8 if kind == 1 else 4
        else:
            raise AnkiImportError("damaged message in the Anki export")
        if offset + size > len(data):
            raise AnkiImportError("damaged message in the Anki export")
        yield tag >> 3, data[offset:offset + size]
        offset += size


def _message_field(data: bytes, number: int, default: Any) -> Any:
    found = default
    for field, value in _message_fields(data):
        if field == number and isinstance(value, type(default)):
            found = value
    return found


def read_media_list(archive: zipfile.ZipFile) -> list[tuple[str, str]]:
    """(name inside the zip, file name in Anki) of every media file."""

    names = set(archive.namelist())
    if "media" not in names:
        return []
    data = read_export_file(archive, "media")
    if _is_compressed_export(names):
        entries = []
        listed = [value for field, value in _message_fields(data) if field == 1 and isinstance(value, bytes)]
        for index, entry in enumerate(listed):
            source_name = _message_field(entry, 1, b"").decode("utf-8")
            entries.append((str(_message_field(entry, 255, index)), source_name))
    else:
        raw = json.loads(data.decode("utf-8"))
        if not isinstance(raw, dict):
            return []
        entries = [(str(archive_name), str(source_name)) for archive_name, source_name in raw.items()]
    return [entry for entry in entries if entry[0] in names]


def read_models_and_decks(connection: sqlite3.Connection) -> tuple[str, str]:
    """The note types and decks as the JSON that older collections keep in
    ``col``. Newer collections have tables for them; only what the converter
    uses is translated."""

    try:
        tables = {str(row[0]) for row in connection.execute("SELECT name FROM sqlite_master WHERE type = 'table'")}
        if "notetypes" not in tables:
            row = connection.execute("SELECT models, decks FROM col").fetchone()
            if row is None:
                raise AnkiImportError("collection database has no col row")
            return row[0], row[1]
        models: dict[str, dict[str, Any]] = {}
        for model_id, name, config in connection.execute("SELECT id, name, config FROM notetypes ORDER BY id"):
            models[str(model_id)] = {
                "id": model_id, "name": name, "type": _message_field(config, 1, 0), "flds": [], "tmpls": [],
            }
        for model_id, name in connection.execute("SELECT ntid, name FROM fields ORDER BY ntid, ord"):
            if str(model_id) in models:
                models[str(model_id)]["flds"].append({"name": name})
        for model_id, template_ord, config in connection.execute(
            "SELECT ntid, ord, config FROM templates ORDER BY ntid, ord"
        ):
            if str(model_id) in models:
                question = _message_field(config, 1, b"").decode("utf-8", "replace")
                models[str(model_id)]["tmpls"].append({"ord": template_ord, "qfmt": question})
        decks = {
            str(deck_id): {"id": deck_id, "name": str(name).replace("\x1f", "::")}
            for deck_id, name in connection.execute("SELECT id, name FROM decks ORDER BY id")
        }
    except sqlite3.Error as exc:
        raise AnkiImportError(f"cannot read the note types and decks: {exc}") from exc
    return json.dumps(models), json.dumps(decks)


def _compare_names(left: str, right: str) -> int:
    left, right = left.casefold(), right.casefold()
    return (left > right) - (left < right)


def _read_collection(apkg_path: Path) -> tuple[sqlite3.Connection, tempfile.TemporaryDirectory[str]]:
    try:
        archive = zipfile.ZipFile(apkg_path)
    except (OSError, zipfile.BadZipFile) as exc:
        raise AnkiImportError(f"cannot open {apkg_path}: {exc}") from exc

    temp_dir = tempfile.TemporaryDirectory(prefix="kindle-anki-")
    try:
        names = set(archive.namelist())
        if "collection.anki21" in names:
            collection_name = "collection.anki21"
        elif _is_compressed_export(names):
            collection_name = "collection.anki21b"
        elif "collection.anki2" in names:
            collection_name = "collection.anki2"
        else:
            raise AnkiImportError(".apkg has no collection.anki21 or collection.anki2")

        collection_path = Path(temp_dir.name) / collection_name
        collection_path.write_bytes(read_export_file(archive, collection_name))
        archive.close()
        connection = sqlite3.connect(collection_path)
        # Newer collections declare name columns with Anki's own collation.
        connection.create_collation("unicase", _compare_names)
        return connection, temp_dir
    except Exception:
        archive.close()
        temp_dir.cleanup()
        raise
