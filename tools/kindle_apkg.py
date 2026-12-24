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

from kindle_math import formulas_to_html, has_formula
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


# Raised and lowered text. Characters that every font has are used directly, so
# "10<sup>-3</sup>" is right on an option button too; anything else is written
# "x^(a+b)" or "f_(ck)" and marked, and the card screen draws it raised or lowered.
_SUPERSCRIPT = dict(zip("0123456789+-\u2212\u2013=()ni", "⁰¹²³⁴⁵⁶⁷⁸⁹⁺⁻⁻⁻⁼⁽⁾ⁿⁱ"))
_SUBSCRIPT = dict(zip("0123456789+-\u2212\u2013=()", "₀₁₂₃₄₅₆₇₈₉₊₋₋₋₌₍₎"))
# Raised for looks only: "1<sup>st</sup>", and footnote marks like "[1]".
_RAISED_AS_IS = re.compile(r"st|nd|rd|th|TM|[®©™°′″*]+|[\[(（〔【].*[\])）〕】]")
_MAX_SCRIPT = 20


def _script_text(kind: str, content: str) -> tuple[str, str | None]:
    """Plain text for the inside of <sup> or <sub>, and the mark it needs."""

    if not content or len(content) > _MAX_SCRIPT or "\n" in content:
        return content, None
    if kind == "sup" and content in ("o", "O", "○"):
        return "°", None
    table = _SUPERSCRIPT if kind == "sup" else _SUBSCRIPT
    if all(char in table for char in content):
        return "".join(table[char] for char in content), None
    if kind == "sup" and _RAISED_AS_IS.fullmatch(content):
        return content, "sup"
    sign = "^" if kind == "sup" else "_"
    return sign + (content if len(content) == 1 else f"({content})"), kind


# What a deck's author made stand out: bold, underlined, coloured or
# highlighted. E-ink has no colours, so all of it becomes bold.
_STYLE_TAGS = {"b", "strong", "u", "ins", "mark", "font", "span", "em", "i", "a", "div", "p"}
_BOLD_TAGS = {"b", "strong", "u", "ins", "mark"}
_PLAIN_COLOURS = {
    "", "black", "white", "gray", "grey", "silver", "dimgray", "dimgrey", "darkgray", "darkgrey",
    "lightgray", "lightgrey", "gainsboro", "whitesmoke", "snow", "ivory", "inherit", "initial",
    "unset", "revert", "currentcolor", "transparent", "none", "windowtext", "canvastext", "window",
}
# Text pasted from a web page brings its near-black; only a real colour counts.
_COLOUR_SPREAD = 60


def _attribute(tag: str, name: str) -> str:
    match = re.search(r"\s" + name + r"\s*=\s*(?:\"([^\"]*)\"|'([^']*)'|([^\s>]+))", tag, re.IGNORECASE)
    return next((group for group in match.groups() if group is not None), "") if match else ""


def _is_colour(value: str) -> bool:
    value = re.sub(r"\s*!important", "", value.strip().lower())
    if re.fullmatch(r"#[0-9a-f]{3,4}", value):
        channels = [int(char * 2, 16) for char in value[1:4]]
    elif re.fullmatch(r"#(?:[0-9a-f]{6}|[0-9a-f]{8})", value):
        channels = [int(value[index:index + 2], 16) for index in (1, 3, 5)]
    elif value.startswith("rgb"):
        channels = [int(number) for number in re.findall(r"[0-9]+", value)[:3]]
        if len(channels) < 3 or re.search(r"[,/]\s*0(?:\.0*)?%?\s*\)$", value) and value.startswith("rgba"):
            return False
    else:
        return re.fullmatch(r"[a-z]+", value) is not None and value not in _PLAIN_COLOURS
    return max(channels) - min(channels) > _COLOUR_SPREAD


def _stands_out(name: str, tag: str) -> bool:
    if name in _BOLD_TAGS:
        return True
    if name == "font" and _is_colour(_attribute(tag, "color")):
        return True
    for rule in _attribute(tag, "style").split(";"):
        key, _, value = rule.partition(":")
        key, value = key.strip().lower(), value.strip().lower()
        if key == "font-weight" and re.match(r"bold|[6-9]00", value):
            return True
        if key in ("text-decoration", "text-decoration-line") and "underline" in value:
            return True
        if key in ("color", "background", "background-color") and _is_colour(value):
            return True
    return False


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
        # For each part: whether it stands out, and its raised/lowered run as
        # (kind, number), if any.
        self.looks: list[tuple[bool, tuple[str, int] | None]] = []
        self.styles: list[tuple[str, bool]] = []
        # Open <sup>/<sub> as (kind, first part inside).
        self.scripts: list[tuple[str, int]] = []
        self.script_count = 0

    def _add(self, text: str) -> None:
        self.parts.append(text)
        self.looks.append((any(bold for _, bold in self.styles), None))

    def _close_script(self, kind: str) -> None:
        if not self.scripts or self.scripts[-1][0] != kind:
            return
        _, start = self.scripts.pop()
        content = "".join(self.parts[start:]).strip()
        text, mark = _script_text(kind, content)
        if text == content and mark is None:
            return
        bold = any(look[0] for look in self.looks[start:])
        del self.parts[start:], self.looks[start:]
        self.script_count += 1
        self.parts.append(text)
        self.looks.append((bold, (mark, self.script_count) if mark else None))

    def _close_style(self, tag: str) -> None:
        for index in range(len(self.styles) - 1, -1, -1):
            if self.styles[index][0] == tag:
                del self.styles[index:]
                return

    def _open(self, tag: str) -> None:
        # A table row stays on one line with " | " between cells; list items
        # get "• " or their number.
        if tag in ("td", "th"):
            # The row (or the table) already started a line.
            self._add(" | " if self.cells else "")
            self.cells += 1
        elif tag == "tr":
            self.cells = 0
            self._add("\n")
        elif tag in ("ul", "ol"):
            self.lists.append([int(tag == "ol"), 0])
            self._add("\n")
        elif tag == "li":
            marker = "• "
            if self.lists:
                self.lists[-1][1] += 1
                if self.lists[-1][0]:
                    marker = f"{self.lists[-1][1]}. "
            self._add("\n" + marker)
        elif tag == "br" or tag in self.BLOCK_TAGS:
            self._add("\n")

    def handle_starttag(self, tag: str, attrs: list[tuple[str, str | None]]) -> None:
        del attrs
        if tag == "p":
            self._close_style("p")
        self._open(tag)
        if tag in ("sup", "sub"):
            self.scripts.append((tag, len(self.parts)))
        elif tag in _STYLE_TAGS:
            self.styles.append((tag, _stands_out(tag, self.get_starttag_text() or "")))

    def handle_startendtag(
        self, tag: str, attrs: list[tuple[str, str | None]]
    ) -> None:
        del attrs
        self._open(tag)

    def handle_endtag(self, tag: str) -> None:
        if tag in ("sup", "sub"):
            self._close_script(tag)
            return
        self._close_style(tag)
        if tag in ("td", "th", "tr", "li"):
            return
        if tag in ("ul", "ol") and self.lists:
            self.lists.pop()
        if tag in self.BLOCK_TAGS:
            self._add("\n")

    def handle_data(self, data: str) -> None:
        self._add(data)


_UNSUPPORTED_MARKUP = re.compile(
    r"<\s*(?:script|style|math|canvas)\b",
    re.IGNORECASE,
)


def _extract(value: str) -> _TextExtractor:
    parser = _TextExtractor()
    parser.feed(formulas_to_html(value))
    parser.close()
    return parser


_MAY_HAVE_MARKS = re.compile(
    r"<\s*(?:b|strong|u|ins|mark|font|sup|sub)\b|<[^>]*\sstyle\s*=", re.IGNORECASE
)
MAX_MARKS = 200


def text_marks(text: str, sources: list[str]) -> list[list[Any]]:
    """Where ``text`` stands out: [start, length, kind] in characters, kind
    "b" (bold), "sup" or "sub".

    ``sources`` are the HTML fields the text was made from. The two differ in
    spaces only, or one is a part of the other, so they are matched up by
    their other characters.
    """

    if not any(_MAY_HAVE_MARKS.search(source) or has_formula(source) for source in sources):
        return []
    solid = [index for index, char in enumerate(text) if not char.isspace()]
    target = "".join(text[index] for index in solid)
    looks: list[tuple[bool, Any]] = [(False, None)] * len(solid)
    cursor = 0
    for number, source in enumerate(sources):
        parser = _extract(source)
        chars: list[str] = []
        found: list[tuple[bool, Any]] = []
        for part, (bold, script) in zip(parser.parts, parser.looks):
            for char in part:
                if not char.isspace():
                    chars.append(char)
                    found.append((bold, (number, *script) if script else None))
        joined = "".join(chars)
        if not joined or not target:
            continue
        at = target.find(joined, cursor)
        if at >= 0:
            looks[at:at + len(found)] = found
            cursor = at + len(found)
        elif len(sources) == 1:
            at = joined.find(target)
            if at >= 0:
                looks = found[at:at + len(solid)]
    # All of it in bold says nothing.
    if all(bold for bold, _ in looks):
        looks = [(False, script) for _, script in looks]

    marks: list[list[Any]] = []
    for kind_of in (lambda look: ("b", 0) if look[0] else None, lambda look: look[1]):
        run = None
        for position, look in zip(solid, looks):
            key = kind_of(look)
            if key is not None and run is not None and run[0] == key:
                run[2] = position
                continue
            if run is not None:
                marks.append([run[1], run[2] - run[1] + 1, run[3]])
            run = None if key is None else [key, position, position, "b" if key[0] == "b" else key[1]]
        if run is not None:
            marks.append([run[1], run[2] - run[1] + 1, run[3]])
    marks.sort(key=lambda mark: (mark[0], mark[2]))
    return marks[:MAX_MARKS]


def html_to_text(value: str) -> str:
    """Convert common Anki formatting while keeping the result device-friendly."""

    text = "".join(_extract(value).parts).replace("\r\n", "\n").replace("\r", "\n")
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
    """Plain text for a field. Images are extracted separately. Cloze markup is
    rendered before this in cloze notes; in others Anki shows it as it is."""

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
