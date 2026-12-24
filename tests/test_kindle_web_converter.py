#!/usr/bin/env python3
"""Conformance tests: the browser converter must agree with the desktop one.

The web importer (plugin/kindleanki.koplugin/web/*.js) is a port of the
Python pipeline in tools/. These tests run both on the same synthetic
.apkg files through Node and require field-identical packs, identical zip
layouts, and identical inspect reports, so the two paths cannot drift.
"""

from __future__ import annotations

import copy
from html import unescape
from html.entities import html5
import json
import os
from pathlib import Path
from random import Random
import shutil
import sqlite3
import subprocess
import sys
import tempfile
import unittest
import zipfile

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "tools"))
sys.path.insert(0, str(ROOT / "tests"))

import kindle_anki_importer as converter  # noqa: E402
import kindle_math  # noqa: E402
from test_kindle_cards import (  # noqa: E402
    FORMULAS,
    HIDDEN,
    LETTERED,
    NAMED_OPTIONS,
    MARKED,
    OPTIONS_MARKED,
    _cloze_model,
    _make_apkg,
    _make_quirks_apkg,
    _make_shapes_apkg,
    _make_unrecognised_apkg,
    _model,
    _write_collection,
    option_card,
)

from kindle_anki_importer import import_apkg, inspect_apkg  # noqa: E402
from kindle_apkg import NoImportableCardsError  # noqa: E402
from kindle_bundle import write_kindle_bundle  # noqa: E402

NODE = shutil.which("node")
# CI sets KINDLE_ANKI_REQUIRE_TOOLS=1 so a missing interpreter fails the run
# instead of skipping these tests silently.
REQUIRE_TOOLS = os.environ.get("KINDLE_ANKI_REQUIRE_TOOLS") == "1"

RUNNER = ROOT / "tests" / "node" / "run_converter.js"
WEB_DIR = ROOT / "plugin" / "kindleanki.koplugin" / "web"

AI = {
    "endpoint": "https://api.example/v1",
    "model": "demo-model",
    "api_key": "pack-test-key",
}


def _run_node(*args: object) -> subprocess.CompletedProcess[str]:
    result = subprocess.run(
        [NODE, *map(str, args)],
        capture_output=True,
        text=True,
        timeout=180,
    )
    if result.returncode != 0:
        raise AssertionError("node converter failed:\n" + result.stderr)
    return result


def _convert_both(apkg: Path, temp: Path, *, title: str | None = None):
    """Return (python_package, python_zip_path, js_package, js_zip_path)."""

    python_package = import_apkg(apkg, AI, title=title)
    python_dir = temp / "python-out"
    python_zip = write_kindle_bundle(copy.deepcopy(python_package), apkg, python_dir)["zip"]

    js_package_path = temp / "js-package.json"
    js_zip_path = temp / "js-bundle.zip"
    args = [RUNNER, apkg, js_package_path, js_zip_path]
    if title is not None:
        args = [RUNNER, "--title", title, apkg, js_package_path, js_zip_path]
    _run_node(*args)
    js_package = json.loads(js_package_path.read_text(encoding="utf-8"))
    return python_package, python_zip, js_package, js_zip_path


def _model(model_id: int, name: str, fields: list[str]) -> dict:
    return {
        "id": model_id,
        "name": name,
        "flds": [{"name": field, "ord": index} for index, field in enumerate(fields)],
        "tmpls": [{"name": "Card 1", "ord": 0, "qfmt": "{{Question}}", "afmt": "{{Answer}}"}],
    }


def _write_apkg(path: Path, models: dict, decks: dict, notes: list[tuple], cards: list[tuple],
                media: dict | None = None) -> None:
    with tempfile.TemporaryDirectory(prefix="kindle-web-fixture-") as temp:
        db_path = Path(temp) / "collection.anki2"
        connection = sqlite3.connect(db_path)
        connection.executescript(
            """
            CREATE TABLE col (id INTEGER PRIMARY KEY, models TEXT NOT NULL, decks TEXT NOT NULL);
            CREATE TABLE notes (id INTEGER PRIMARY KEY, mid INTEGER NOT NULL, tags TEXT, flds TEXT);
            CREATE TABLE cards (id INTEGER PRIMARY KEY, nid INTEGER NOT NULL, did INTEGER NOT NULL, ord INTEGER NOT NULL);
            """
        )
        connection.execute(
            "INSERT INTO col (id, models, decks) VALUES (1, ?, ?)",
            (json.dumps(models), json.dumps(decks)),
        )
        connection.executemany(
            "INSERT INTO notes (id, mid, tags, flds) VALUES (?, ?, ?, ?)", notes)
        connection.executemany(
            "INSERT INTO cards (id, nid, did, ord) VALUES (?, ?, ?, 0)", cards)
        connection.commit()
        connection.close()
        with zipfile.ZipFile(path, "w", zipfile.ZIP_DEFLATED) as archive:
            archive.write(db_path, "collection.anki2")
            for entry_name, payload in (media or {}).items():
                archive.writestr(entry_name, payload)


@unittest.skipIf(NODE is None and not REQUIRE_TOOLS, "node is not available")
class WebConverterConformance(unittest.TestCase):
    def setUp(self) -> None:
        self.assertIsNotNone(NODE, "node is required when KINDLE_ANKI_REQUIRE_TOOLS=1")

    def test_package_matches_python(self) -> None:
        with tempfile.TemporaryDirectory(prefix="kindle-web-") as temp:
            apkg = Path(temp) / "demo.apkg"
            _make_apkg(apkg)
            python_package, _, js_package, _ = _convert_both(apkg, Path(temp))
        self.assertEqual(js_package, python_package)

    def test_zip_layout_and_content_match_python(self) -> None:
        with tempfile.TemporaryDirectory(prefix="kindle-web-zip-") as temp:
            apkg = Path(temp) / "demo.apkg"
            _make_apkg(apkg)
            _, python_zip, _, js_zip = _convert_both(apkg, Path(temp))
            with zipfile.ZipFile(js_zip) as js_archive, zipfile.ZipFile(python_zip) as py_archive:
                self.assertEqual(set(js_archive.namelist()), set(py_archive.namelist()))
                js_json = json.loads(js_archive.read("Kindle Demo.kindle-anki.json"))
                py_json = json.loads(py_archive.read("Kindle Demo.kindle-anki.json"))
                self.assertEqual(js_json, py_json)
                self.assertEqual(
                    js_archive.read("Kindle Demo.kindle-anki.media/question.jpg"),
                    py_archive.read("Kindle Demo.kindle-anki.media/question.jpg"),
                )
        self.assertEqual(js_json["format"], "kindle-anki")
        self.assertNotIn("api_key", js_json.get("ai") or {})
        self.assertNotIn("report", js_json)

    def test_inspect_matches_python(self) -> None:
        with tempfile.TemporaryDirectory(prefix="kindle-web-inspect-") as temp:
            apkg = Path(temp) / "demo.apkg"
            _make_apkg(apkg)
            out = Path(temp) / "inspect.json"
            _run_node(RUNNER, "--inspect", apkg, out)
            js_inspect = json.loads(out.read_text(encoding="utf-8"))
        py_inspect = None
        with tempfile.TemporaryDirectory(prefix="kindle-web-inspect-py-") as temp:
            apkg = Path(temp) / "demo.apkg"
            _make_apkg(apkg)
            py_inspect = inspect_apkg(apkg)
        self.assertEqual(js_inspect, py_inspect)

    def test_title_override_and_chinese_zip_name(self) -> None:
        with tempfile.TemporaryDirectory(prefix="kindle-web-title-") as temp:
            apkg = Path(temp) / "demo.apkg"
            _make_apkg(apkg)
            python_package, python_zip, js_package, js_zip = _convert_both(
                apkg, Path(temp), title="我的错题本")
            self.assertEqual(js_package, python_package)
            with zipfile.ZipFile(js_zip) as js_archive, zipfile.ZipFile(python_zip) as py_archive:
                self.assertEqual(set(js_archive.namelist()), set(py_archive.namelist()))
                self.assertIn("我的错题本.kindle-anki.json", js_archive.namelist())

    def test_large_field_uses_overflow_pages(self) -> None:
        big_back = "很长的解析。" + "补充说明内容。" * 8000
        with tempfile.TemporaryDirectory(prefix="kindle-web-overflow-") as temp:
            apkg = Path(temp) / "big.apkg"
            deck_id = 1_700_000_000_002
            _write_apkg(
                apkg,
                {"1": _model(1, "Basic", ["Front", "Back"])},
                {str(deck_id): {"id": deck_id, "name": "Overflow::Deck"}},
                [(100, 1, "", ("short question\x1f" + big_back))],
                [(200, 100, deck_id)],
            )
            python_package, _, js_package, _ = _convert_both(apkg, Path(temp))
        self.assertEqual(len(js_package["cards"]), 1)
        self.assertEqual(js_package, python_package)
        self.assertGreater(len(js_package["cards"][0]["back"]), 50000)

    def test_answer_parsing_variants_match(self) -> None:
        deck_id = 1_700_000_000_003
        models = {
            "1": _model(1, "Single Choice", ["Question", "Option A", "Option B", "Option C", "Answer"]),
            "2": _model(2, "Embedded", ["Front", "Back"]),
        }
        notes = [
            (100, 1, "", "数字题\x1f甲\x1f乙\x1f丙\x1f2"),
            (101, 1, "", "字母题\x1f甲\x1f乙\x1f丙\x1fA、C"),
            (102, 1, "", "文本题\x1f甲\x1f乙\x1f丙\x1f乙"),
            (103, 2, "", "下列哪些是对的？\nA. 一\nB. 二\nC. 三\x1fA、C\n解析"),
        ]
        with tempfile.TemporaryDirectory(prefix="kindle-web-answers-") as temp:
            apkg = Path(temp) / "answers.apkg"
            _write_apkg(apkg, models, {str(deck_id): {"id": deck_id, "name": "Answers"}},
                        notes, [(200, 100, deck_id), (201, 101, deck_id), (202, 102, deck_id), (203, 103, deck_id)])
            python_package, _, js_package, _ = _convert_both(apkg, Path(temp))
        self.assertEqual(js_package, python_package)
        self.assertEqual(js_package["cards"][0]["correct_indices"], [1])
        self.assertEqual(js_package["cards"][1]["correct_indices"], [0, 2])
        self.assertEqual(js_package["cards"][2]["correct_indices"], [1])
        self.assertEqual(js_package["cards"][3]["type"], "choice")

    def test_media_name_dedup_matches(self) -> None:
        deck_id = 1_700_000_000_004
        models = {"1": _model(1, "Basic", ["Front", "Back"])}
        notes = [
            (100, 1, "", '题目一<br><img src="dup.jpg">\x1f答案一'),
            (101, 1, "", '题目二<br><img src="dup.jpg">\x1f答案二'),
        ]
        with tempfile.TemporaryDirectory(prefix="kindle-web-media-") as temp:
            apkg = Path(temp) / "media.apkg"
            _write_apkg(
                apkg, models, {str(deck_id): {"id": deck_id, "name": "Media::Deck"}},
                notes, [(200, 100, deck_id), (201, 101, deck_id)],
                media={"media": json.dumps({"0": "dup.jpg", "1": "dup.jpg"}),
                       "0": b"image-one-bytes", "1": b"image-two-bytes"},
            )
            python_package, python_zip, js_package, js_zip = _convert_both(apkg, Path(temp))
            self.assertEqual(js_package, python_package)
            with zipfile.ZipFile(js_zip) as js_archive, zipfile.ZipFile(python_zip) as py_archive:
                self.assertEqual(set(js_archive.namelist()), set(py_archive.namelist()))

    def test_field_mapping_matches_python(self) -> None:
        with tempfile.TemporaryDirectory(prefix="kindle-web-map-") as temp:
            apkg = Path(temp) / "demo.apkg"
            _make_apkg(apkg)
            mapping = {"1": {"front": [0], "back": [0, 1]}, "5": {"front": [0], "back": [0, 2, 3]}}
            map_path = Path(temp) / "mapping.json"
            map_path.write_text(json.dumps(mapping), encoding="utf-8")
            js_package_path = Path(temp) / "js.json"
            _run_node(RUNNER, "--map", map_path, apkg, js_package_path)
            js_package = json.loads(js_package_path.read_text(encoding="utf-8"))
            python_package = import_apkg(apkg, AI, field_mapping=mapping)
        self.assertEqual(js_package, python_package)

    def test_no_ai_leaves_empty_profile(self) -> None:
        with tempfile.TemporaryDirectory(prefix="kindle-web-noai-") as temp:
            apkg = Path(temp) / "demo.apkg"
            _make_apkg(apkg)
            js_package_path = Path(temp) / "js.json"
            _run_node(RUNNER, "--no-ai", apkg, js_package_path)
            js_package = json.loads(js_package_path.read_text(encoding="utf-8"))
            python_package = import_apkg(apkg, None)
        self.assertEqual(js_package, python_package)

    def test_anki_style_ordinal_comments_schema(self) -> None:
        """Real Anki exports annotate columns with /* n */ ordinal comments;
        the browser's SQLite reader must parse them like the real engine."""
        deck_id = 1_700_000_000_009
        models = {
            "1": _model(1, "Basic", ["Front", "Back"]),
            "2": _model(2, "Single Choice",
                        ["Question", "Option A", "Option B", "Answer"]),
        }
        with tempfile.TemporaryDirectory(prefix="kindle-web-annot-") as temp:
            apkg = Path(temp) / "annotated.apkg"
            with tempfile.TemporaryDirectory() as db_temp:
                db_path = Path(db_temp) / "collection.anki2"
                connection = sqlite3.connect(db_path)
                connection.executescript(
                    """
                    CREATE TABLE col (
                        /* 0 */ id INTEGER PRIMARY KEY,
                        /* 1 */ crt INTEGER NOT NULL,
                        /* 2 */ mod INTEGER NOT NULL,
                        /* 3 */ scm INTEGER NOT NULL,
                        /* 4 */ ver INTEGER NOT NULL,
                        /* 5 */ tmz TEXT NOT NULL,
                        /* 6 */ models TEXT NOT NULL,
                        /* 7 */ decks TEXT NOT NULL
                    );
                    CREATE TABLE notes (
                        /* 0 */ id INTEGER PRIMARY KEY,
                        /* 1 */ guid TEXT NOT NULL,
                        /* 2 */ mid INTEGER NOT NULL,
                        /* 3 */ mod INTEGER INTEGER NOT NULL,
                        /* 4 */ usn INTEGER NOT NULL,
                        /* 5 */ tags TEXT NOT NULL,
                        /* 6 */ flds TEXT NOT NULL,
                        /* 7 */ sfld INTEGER NOT NULL,
                        /* 8 */ csum INTEGER NOT NULL,
                        /* 9 */ flags INTEGER NOT NULL,
                        /* 10 */ data TEXT NOT NULL
                    );
                    CREATE TABLE cards (
                        /* 0 */ id INTEGER PRIMARY KEY,
                        /* 1 */ nid INTEGER NOT NULL,
                        /* 2 */ did INTEGER NOT NULL,
                        /* 3 */ ord INTEGER NOT NULL,
                        /* 4 */ usn INTEGER NOT NULL,
                        /* 5 */ type INTEGER NOT NULL
                    );
                    """
                )
                connection.execute(
                    "INSERT INTO col (id, crt, mod, scm, ver, tmz, models, decks)"
                    " VALUES (1, 0, 0, 0, 11, 'UTC', ?, ?)",
                    (json.dumps(models), json.dumps({str(deck_id): {"id": deck_id, "name": "Annotated::Deck"}})),
                )
                connection.executemany(
                    "INSERT INTO notes (id, guid, mid, mod, usn, tags, flds, sfld, csum, flags, data)"
                    " VALUES (?, ?, ?, 0, 0, ?, ?, 0, 0, 0, '')",
                    [
                        (100, "g1", 1, "", "注释卡正面\x1f注释卡背面"),
                        (101, "g2", 2, "", "注释选择题\x1f甲\x1f乙\x1fA"),
                    ],
                )
                connection.executemany(
                    "INSERT INTO cards (id, nid, did, ord, usn, type) VALUES (?, ?, ?, 0, 0, 0)",
                    [(200, 100, deck_id), (201, 101, deck_id)],
                )
                connection.commit()
                connection.close()
                with zipfile.ZipFile(apkg, "w", zipfile.ZIP_DEFLATED) as archive:
                    archive.write(db_path, "collection.anki2")
            js_package_path = Path(temp) / "js.json"
            _run_node(RUNNER, "--no-ai", apkg, js_package_path)
            js_package = json.loads(js_package_path.read_text(encoding="utf-8"))
            python_package = import_apkg(apkg, None)
        self.assertEqual(js_package, python_package)
        self.assertEqual(len(python_package["cards"]), 2)
        self.assertEqual(python_package["cards"][0]["front"], "注释卡正面")

    def _in_js(self, expression: str, cases: list) -> list:
        script = (
            "const C = require(process.argv[1]);"
            "const cases = JSON.parse(require('fs').readFileSync(0, 'utf8'));"
            f"process.stdout.write(JSON.stringify({expression}))"
        )
        result = subprocess.run(
            [NODE, "-e", script, str(WEB_DIR / "convert.js")], input=json.dumps(cases),
            capture_output=True, text=True, encoding="utf-8", timeout=60)
        self.assertEqual(result.returncode, 0, result.stderr)
        return json.loads(result.stdout)

    def test_the_page_never_mixes_two_files(self) -> None:
        result = subprocess.run([NODE, str(ROOT / "tests" / "node" / "run_page_files.js")],
                                capture_output=True, text=True, encoding="utf-8", timeout=60)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("ALL OK", result.stdout)

    def test_named_characters_match_python(self) -> None:
        cases = [f"&{name}" for name in html5 if name.endswith(";")]
        cases += ["&nosuch;", "&AMP", "&#0;", "&#xD800;", "&#x1F600;", *(f"&#{code};" for code in range(130, 160))]
        cases = [case for case in cases if case not in ("&#141;", "&#143;", "&#144;", "&#157;", "&AMP")]
        self.assertEqual(self._in_js("cases.map(C.decodeEntities)", cases), [unescape(case) for case in cases])

    def test_the_right_options_match_what_is_written_down(self) -> None:
        self.assertEqual(
            self._in_js("cases.map(([q, a]) => C.embeddedChoice(C.clean(q), C.clean(a), [q], [a])).map(f => f && f[2])",
                        LETTERED),
            [expected for _, _, expected in LETTERED])
        self.assertEqual(
            self._in_js("cases.map(([a, o]) => C.correctIndices(a, "
                        "(o.map ? o : C.packedOptionParts(o)).map(C.clean), !o.map))", NAMED_OPTIONS),
            [expected for _, _, expected in NAMED_OPTIONS])
        self.assertEqual(self._in_js("cases.map(([s]) => C.expectedAnswers(s, 1))", HIDDEN),
                         [expected for _, expected in HIDDEN])

    def test_formulas_match_python(self) -> None:
        pieces = [
            *("{ } { } ^ _ ^ _ & &amp; \\\\ \\% \\{ \\} \\, \\! ~ ' a b x 1 20 3.5 + - = <b> <br> &lt; ( ) [ ] | / , 混凝土 𠮷 · "
              "$ \\left( \\right. \\frac{a}{b} \\frac12 \\sqrt[3] \\hline \\begin{array}{cc} \\end{array} \\begin{bmatrix} "
              "\\end{bmatrix} \\begin{aligned} \\end{aligned} \\sqrt \\text{ \\mathrm{ \\mathbf \\bar \\vec{ \\not \\sin \\sum "
              "\\times \\leqslant \\alpha \\underset \\binom \\pmod \\tag{1} \\operatorname* \\unknown \\constructor "
              "− ∗ ! \\overline{ \\widehat \\vec{AB} \\cup &leq; &plus; &foo; &x; &#150; \\( [$] [/$] [latex]").split(" "), " ",
        ]
        random = Random(5)
        cases = [source for source, _ in FORMULAS]
        cases += [f"\\(\\{name}{{x}} 2\\) \\(a\\{name} b\\)" for name in sorted(kindle_math._SYMBOLS)]
        cases += ["前\\(" + "".join(random.choices(pieces, k=random.randint(1, 14))) + "\\)" for _ in range(4000)]
        for source, theirs in zip(cases, self._in_js("cases.map(C.formulasToHtml)", cases)):
            if theirs != kindle_math.formulas_to_html(source):
                self.assertEqual(theirs, kindle_math.formulas_to_html(source), source)

    def test_marks_match_python(self) -> None:
        cases = [[html] for html, _, _ in MARKED] + [
            ["<b>甲</b>乙", "丙<u>丁</u>"], ["<p style='color:red'>一<p>二</p>"], ["a<sup>未闭合 <b>粗</b>"],
            ["<div>甲<b> 乙</b></div><div><u>丁</u></div>"], ["𠮷<b>野</b>家<sup>𠮷</sup>"], ["<ul><li><b>1</b>2</ul>"],
        ]
        expected = []
        for sources in cases:
            card = {"front": "\n".join(converter._clean(source) for source in sources), "back": "甲"}
            converter._add_marks(card, sources, sources[:1])
            expected.append(card)
        script = (
            "const C = require(process.argv[1]);"
            "const cases = JSON.parse(require('fs').readFileSync(0, 'utf8'));"
            "console.log(JSON.stringify(cases.map(s => {"
            " const card = {front: s.map(C.clean).join('\\n'), back: '甲'};"
            " C.addMarks(card, s, s.slice(0, 1)); return card; })))"
        )
        result = subprocess.run(
            [NODE, "-e", script, str(WEB_DIR / "convert.js")], input=json.dumps(cases),
            capture_output=True, text=True, encoding="utf-8", timeout=60)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(json.loads(result.stdout), expected)

    def test_marks_of_options_match_python(self) -> None:
        cases = [case[:2] for case in OPTIONS_MARKED] + [
            ("𠮷f<sub>ck</sub><br>A. 𠮷f<sub>ck</sub><br>B. A<sub>s</sub>", "A. 𠮷f<sub>ck</sub>"),
        ]
        expected = []
        for question, answer in cases:
            card = option_card(question, answer)
            expected.append({key: value for key, value in card.items() if value})
        script = (
            "const C = require(process.argv[1]);"
            "const cases = JSON.parse(require('fs').readFileSync(0, 'utf8'));"
            "console.log(JSON.stringify(cases.map(([q, a]) => {"
            " const front = C.clean(q), back = C.clean(a), found = C.embeddedChoice(front, back, [q], [a]);"
            " const card = {front: found[0], back, options: found[1], correct_indices: found[2]};"
            " C.addMarks(card, [q], [a], front); return card; })))"
        )
        result = subprocess.run(
            [NODE, "-e", script, str(WEB_DIR / "convert.js")], input=json.dumps(cases),
            capture_output=True, text=True, encoding="utf-8", timeout=60)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(json.loads(result.stdout), expected)

    def test_options_in_their_own_fields_keep_subscripts(self) -> None:
        models = {
            "5": _model(5, "Packed Choice", ["question", "options", "answer", "notes"]),
            "3": _model(3, "Single Choice", ["Question", "A", "B", "C", "Answer", "Explanation"]),
        }
        notes = [
            (1, 5, "哪个是设计值？\x1ff<sub>cd</sub>||<b>f<sub>ck</sub></b>||甲\x1f2\x1f见规范"),
            (2, 3, "哪个是设计值？\x1ff<sub>ck</sub>\x1f\x1f<b>f<sub>cd</sub></b>\x1fC\x1f"),
        ]
        with tempfile.TemporaryDirectory(prefix="kindle-web-options-") as temp:
            apkg, output = Path(temp) / "options.apkg", Path(temp) / "js.json"
            _write_collection(apkg, models, notes, [(11, 1, 0), (12, 2, 0)])
            _run_node(RUNNER, "--no-ai", apkg, output)
            python_package = import_apkg(apkg, None)
            self.assertEqual(json.loads(output.read_text(encoding="utf-8")), python_package)
        packed, separate = python_package["cards"]
        self.assertEqual(packed["options_marks"], [[[1, 5, "sub"]], [[1, 5, "sub"]], []])
        self.assertEqual(separate["options_marks"], [[[1, 5, "sub"]], [[1, 5, "sub"]]])
        self.assertEqual(separate["correct_indices"], [1])

    def test_an_answer_counts_the_options_of_the_note(self) -> None:
        # What is right here is written down, not taken from either converter.
        pictures = "".join(f'<img src="{index}.png">' for index in range(8))
        packed = {
            "2 + 2?": ("2||4||6||8", "2", ["2", "4", "6", "8"], [1]),
            "3 + 3?": ("2||4||6||8", "6", ["2", "4", "6", "8"], [2]),  # no sixth option: the text
            "even?": ("1||2||3||4", "2,4", ["1", "2", "3", "4"], [1, 3]),
            "blue?": ('red||<img src="none.png">||blue||green', "3", ["red", "（图片缺失）", "blue", "green"], [2]),
            "a gap": ("red||||blue||", "3", ["red", "blue"], [1]),
            "heard": ("red||[sound:x.mp3]||blue||green", "3", ["red", "blue", "green"], [1]),
            "too many" + pictures: ('a||<img src="8.png">||c', "3", ["a", "（图片缺失）", "c"], [2]),
        }
        fields = {
            "third": (["a", "", "c", "d"], "C", ["a", "c", "d"], [1]),
            "no fourth": (["a", "b", "c", "<br>"], "C, because D=mc", ["a", "b", "c"], [2]),
            "by its text": (["2", "4", "6", "8"], "2", ["2", "4", "6", "8"], [0]),
        }
        skipped = {"the sound": "red||[sound:x.mp3]||blue||green", "the gap": "red||||blue"}
        notes = [(index, 5, f"{front}\x1f{raw}\x1f{answer}\x1f")
                 for index, (front, (raw, answer, _, _)) in enumerate(packed.items(), 1)]
        notes += [(index, 3, "\x1f".join([front, *raw, answer, ""]))
                  for index, (front, (raw, answer, _, _)) in enumerate(fields.items(), 50)]
        notes += [(index, 5, f"{front}\x1f{raw}\x1f2\x1f") for index, (front, raw) in enumerate(skipped.items(), 90)]
        media = {str(index): f"{index}.png" for index in range(9)}
        with tempfile.TemporaryDirectory(prefix="kindle-web-answers-") as temp:
            apkg, output = Path(temp) / "answers.apkg", Path(temp) / "js.json"
            _write_apkg(apkg, {
                "5": _model(5, "Packed Choice", ["question", "options", "answer", "notes"]),
                "3": _model(3, "Single Choice", ["Question", "A", "B", "C", "D", "Answer", "Explanation"]),
            }, {"1": {"id": 1, "name": "Deck"}}, [(note, model, "", text) for note, model, text in notes],
                [(note + 1000, note, 1) for note, _, _ in notes],
                {"media": json.dumps(media), **{entry: b"image" for entry in media}})
            # With the answer on the back, where it is written out.
            mapping = {"5": {"front": [0], "back": [2]}, "3": {"front": [0], "back": [5]}}
            (Path(temp) / "map.json").write_text(json.dumps(mapping), encoding="utf-8")
            _run_node(RUNNER, "--no-ai", "--map", Path(temp) / "map.json", apkg, output)
            python_package = import_apkg(apkg, None, field_mapping=mapping)
            self.assertEqual(json.loads(output.read_text(encoding="utf-8")), python_package)
        expected = {**packed, **fields}
        self.assertEqual(python_package["report"]["skipped_reasons"], {"unreadable_correct_answer": len(skipped)})
        self.assertEqual(len(python_package["cards"]), len(expected))
        for card, (front, (_, _, options, correct)) in zip(python_package["cards"], expected.items()):
            with self.subTest(front):
                self.assertEqual((card["options"], card["correct_indices"]), (options, correct))
                self.assertEqual(card["back"], "、".join(f"{'ABCD'[index]}. {options[index]}" for index in correct))

    def test_cloze_and_image_only_cards_match_python(self) -> None:
        with tempfile.TemporaryDirectory(prefix="kindle-web-shapes-") as temp:
            apkg = Path(temp) / "shapes.apkg"
            _make_shapes_apkg(apkg)
            python_package, python_zip, js_package, js_zip = _convert_both(apkg, Path(temp))
            self.assertEqual(js_package, python_package)
            with zipfile.ZipFile(js_zip) as js_archive, zipfile.ZipFile(python_zip) as py_archive:
                self.assertEqual(set(js_archive.namelist()), set(py_archive.namelist()))
            out = Path(temp) / "inspect.json"
            _run_node(RUNNER, "--inspect", apkg, out)
            self.assertEqual(json.loads(out.read_text(encoding="utf-8")), inspect_apkg(apkg))
            mapping = {"1": {"front": [0], "back": []}, "2": {"front": [1], "back": [0]}}
            map_path = Path(temp) / "mapping.json"
            map_path.write_text(json.dumps(mapping), encoding="utf-8")
            mapped_path = Path(temp) / "mapped.json"
            _run_node(RUNNER, "--map", map_path, apkg, mapped_path)
            self.assertEqual(
                json.loads(mapped_path.read_text(encoding="utf-8")),
                import_apkg(apkg, AI, field_mapping=mapping),
            )
        self.assertEqual(python_package["report"]["imported_cards"], 6)

    def test_cloze_markup_in_an_ordinary_note_matches_python(self) -> None:
        with tempfile.TemporaryDirectory(prefix="kindle-web-braces-") as temp:
            apkg = Path(temp) / "braces.apkg"
            _write_apkg(
                apkg, {"1": _model(1, "Basic", ["Front", "Back"])},
                {"1": {"id": 1, "name": "Deck"}},
                [(100, 1, "", "首都是 {{c1::巴黎}}\x1f{{cloze:Text}} 是模板写法")], [(200, 100, 1)])
            python_pack, _zip, node_pack, _zip = _convert_both(apkg, Path(temp))
        self.assertEqual(python_pack["cards"], node_pack["cards"])
        card, = python_pack["cards"]
        self.assertEqual((card["front"], card["back"]), ("首都是 {{c1::巴黎}}", "{{cloze:Text}} 是模板写法"))

    def test_all_skipped_error_matches_python(self) -> None:
        with tempfile.TemporaryDirectory(prefix="kindle-web-skipped-") as temp:
            apkg = Path(temp) / "io.apkg"
            models = {
                "2": _model(2, "Basic", ["Front", "Back"]),
                "3": _cloze_model(3, "Image Occlusion", ["Occlusion", "Image"], "{{cloze:Occlusion}}"),
            }
            _write_collection(
                apkg, models,
                [(100, 3, '{{c1::image-occlusion:rect:left=.1}}\x1f<img src="io.png">'),
                 (101, 2, "word\x1f[sound:w.mp3]")],
                [(200, 100, 0), (201, 101, 0), (202, 101, 1)],
            )
            out = Path(temp) / "error.json"
            _run_node(RUNNER, "--expect-error", apkg, out)
            js_error = json.loads(out.read_text(encoding="utf-8"))
            with self.assertRaises(NoImportableCardsError) as ctx:
                import_apkg(apkg, AI)
        self.assertEqual(js_error["message"], str(ctx.exception))
        self.assertEqual(js_error["report"], ctx.exception.report)
        self.assertEqual(
            js_error["report"]["skipped_reasons"],
            {"empty_back": 1, "image_occlusion": 1, "non_primary_template": 1},
        )

    def test_real_deck_quirks_match_python(self) -> None:
        with tempfile.TemporaryDirectory(prefix="kindle-web-quirks-") as temp:
            apkg = Path(temp) / "quirks.apkg"
            _make_quirks_apkg(apkg)
            python_package, python_zip, js_package, js_zip = _convert_both(apkg, Path(temp))
            self.assertEqual(js_package, python_package)
            with zipfile.ZipFile(js_zip) as js_archive, zipfile.ZipFile(python_zip) as py_archive:
                self.assertEqual(set(js_archive.namelist()), set(py_archive.namelist()))
            out = Path(temp) / "inspect.json"
            _run_node(RUNNER, "--inspect", apkg, out)
            self.assertEqual(json.loads(out.read_text(encoding="utf-8")), inspect_apkg(apkg))

    def test_back_suggestions_match_python(self) -> None:
        with tempfile.TemporaryDirectory(prefix="kindle-web-suggest-") as temp:
            apkg = Path(temp) / "vocab.apkg"
            _make_unrecognised_apkg(apkg)
            out = Path(temp) / "inspect.json"
            _run_node(RUNNER, "--inspect", apkg, out)
            self.assertEqual(json.loads(out.read_text(encoding="utf-8")), inspect_apkg(apkg))

    def test_rejects_non_apkg_name(self) -> None:
        with tempfile.TemporaryDirectory(prefix="kindle-web-reject-") as temp:
            apkg = Path(temp) / "demo.apkg"
            _make_apkg(apkg)
            renamed = Path(temp) / "demo.colpkg"
            shutil.copyfile(apkg, renamed)
            result = subprocess.run(
                [NODE, str(RUNNER), renamed, Path(temp) / "out.json"],
                capture_output=True, text=True, timeout=60,
            )
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("the Kindle importer accepts an .apkg file", result.stderr)


@unittest.skipIf(NODE is None and not REQUIRE_TOOLS, "node is not available")
class WebConverterUnit(unittest.TestCase):
    """Direct checks of the JS-side pieces the conformance fixtures miss."""

    def setUp(self) -> None:
        self.assertIsNotNone(NODE, "node is required when KINDLE_ANKI_REQUIRE_TOOLS=1")

    def test_safe_stem_matches_python(self) -> None:
        from kindle_bundle import safe_stem as python_safe_stem

        runner = ROOT / "tests" / "node" / "run_safe_stem.js"
        cases = ["Kindle::Demo", "A/B\\C:D*E", "Deck. ", ". hidden .", "CON",
                 "com1", "   ", "..", "很长的名字" * 100, ""]
        results = json.loads(subprocess.run(
            [NODE, str(runner), json.dumps(cases)],
            capture_output=True, text=True, timeout=60, check=True,
        ).stdout)
        for case, js_result in zip(cases, results):
            self.assertEqual(js_result, python_safe_stem(case, fallback="kindle-anki"), repr(case))


if __name__ == "__main__":
    unittest.main()
