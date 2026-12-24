#!/usr/bin/env python3
"""Formulas in LaTeX, as Anki keeps them, in plain characters.

``\\(f_{ck} \\geqslant 20\\)`` becomes ``f<sub>ck</sub> ≥ 20``, which the text
extraction then treats like any other raised or lowered text. A Kindle has no
MathJax: this is for the formulas of everyday cards. A fraction becomes a/b,
a root √x, and the rows of an array lines of text.

Ported line by line in plugin/kindleanki.koplugin/web/convert.js
(formulasToHtml); tests require the same result from both.
"""

from __future__ import annotations

import html
import re
import unicodedata
from typing import Callable

# name character name character …
_SYMBOLS = dict(zip(*[iter("""
alpha α beta β gamma γ delta δ epsilon ε varepsilon ε zeta ζ eta η theta θ vartheta θ iota ι kappa κ
lambda λ mu μ nu ν xi ξ omicron ο pi π varpi π rho ρ varrho ρ sigma σ varsigma ς tau τ upsilon υ phi φ
varphi φ chi χ psi ψ omega ω Gamma Γ Delta Δ Theta Θ Lambda Λ Xi Ξ Pi Π Sigma Σ Upsilon Υ Phi Φ Psi Ψ
Omega Ω times × div ÷ pm ± mp ∓ cdot · centerdot · ast * star ⋆ bullet • circ ∘ degree ° oplus ⊕ otimes ⊗
leq ≤ le ≤ leqslant ≤ geq ≥ ge ≥ geqslant ≥ lt < gt > neq ≠ ne ≠ approx ≈ approxeq ≈ thickapprox ≈ equiv ≡
cong ≅ sim ~ thicksim ~ simeq ≃ propto ∝ ll ≪ gg ≫ doteq ≐ leqq ≤ geqq ≥ lesssim ≲ gtrsim ≳ prec ≺ succ ≻
rightarrow → to → longrightarrow → leftarrow ← gets ← longleftarrow ← leftrightarrow ↔ longleftrightarrow ↔
Rightarrow ⇒ Longrightarrow ⇒ implies ⇒ Leftarrow ⇐ Longleftarrow ⇐ impliedby ⇐ Leftrightarrow ⇔
Longleftrightarrow ⇔ iff ⇔ uparrow ↑ downarrow ↓ updownarrow ↕ mapsto ↦ nearrow ↗ searrow ↘ rightleftharpoons ⇌
in ∈ notin ∉ ni ∋ subset ⊂ supset ⊃ subseteq ⊆ supseteq ⊇ nsubseteq ⊈ cup ∪ cap ∩ setminus \\ emptyset ∅
varnothing ∅ forall ∀ exists ∃ nexists ∄ neg ¬ lnot ¬ land ∧ wedge ∧ lor ∨ vee ∨ therefore ∴ because ∵
infty ∞ partial ∂ nabla ∇ hbar ℏ ell ℓ Re ℜ Im ℑ aleph ℵ angle ∠ measuredangle ∠ perp ⊥ parallel ∥ mid | nmid ∤
triangle △ square □ Box □ blacksquare ■ diamond ◇ checkmark ✓ prime ′ dagger † ddagger ‡ surd √ backslash \\
ldots … dots … cdots ⋯ dotsb ⋯ dotsc … vdots ⋮ ddots ⋱ langle ⟨ rangle ⟩ lfloor ⌊ rfloor ⌋ lceil ⌈ rceil ⌉
lbrace { rbrace } lbrack [ rbrack ] vert | lvert | rvert | Vert ‖ lVert ‖ rVert ‖ colon : sum ∑ prod ∏ coprod ∐
int ∫ iint ∬ iiint ∭ oint ∮ bigcup ⋃ bigcap ⋂ bigoplus ⊕ bigvee ⋁ bigwedge ⋀ S § P ¶ pounds £ yen ¥ euro €
copyright © textdegree ° textmu μ textpm ± texttimes × diameter ⌀ smile ⌣ frown ⌢ top ⊤ bot ⊥ vdash ⊢ models ⊨
""".split())] * 2))
_BIG = "∑∏∐∫∬∭∮⋃⋂⋁⋀"
_BLACKBOARD = dict(zip("NRZQCPHE", "ℕℝℤℚℂℙℍ𝔼"))
_FUNCTIONS = set(
    "sin cos tan cot sec csc arcsin arccos arctan sinh cosh tanh coth log ln lg exp max min sup inf lim "
    "limsup liminf det dim ker deg gcd arg Pr hom".split()
)
_ACCENTS = {
    "bar": "\u0304", "overline": "\u0304", "hat": "\u0302", "widehat": "\u0302", "tilde": "\u0303",
    "widetilde": "\u0303", "dot": "\u0307", "ddot": "\u0308", "vec": "\u20d7", "overrightarrow": "\u20d7",
    "acute": "\u0301", "grave": "\u0300", "check": "\u030c", "breve": "\u0306",
}
_SAID = {"bar": "overline", "widehat": "hat", "widetilde": "tilde", "overrightarrow": "vec"}
_PLAIN = re.compile("[A-Za-z0-9.]+")
_FRACTIONS = {"frac", "dfrac", "tfrac", "cfrac"}
_FONTS = {"mathrm", "mathit", "mathsf", "mathtt", "mathcal", "mathscr", "mathfrak", "mathnormal"}
_BOLD = {"mathbf", "boldsymbol", "bm", "pmb"}
_WORDS = {"text", "textrm", "textnormal", "mbox", "hbox", "textsf", "texttt", "textit", "textup", "emph"}
_SPACES = {"quad", "qquad", "enspace", "thinspace", "medspace", "thickspace", "space", "nbsp"}
# Only looks: what they apply to follows and stays.
_IGNORED = set(
    "boxed cancel bcancel xcancel overbrace "
    "underbrace ce displaystyle textstyle scriptstyle scriptscriptstyle limits nolimits left right middle "
    "big Big bigg Bigg bigl bigr bigm Bigl Bigr Bigm biggl biggr Biggl Biggr rm it bf sf tt cal nonumber "
    "notag hline hfill strut mathstrut allowbreak nobreak relax small large normalsize centering".split()
)
_IGNORED_WITH_ARGUMENT = {"color", "textcolor", "label", "cline", "phantom", "hphantom", "vphantom", "end"}
_MATRICES = {"matrix": "[]", "smallmatrix": "[]", "bmatrix": "[]", "pmatrix": "()", "Bmatrix": "{}",
             "vmatrix": "||", "Vmatrix": "‖‖"}
_WITH_COLUMNS = {"array", "tabular", "alignat", "alignedat"}
_WITH_STAR = {"operatorname", "tag", "hspace", "vspace"}

_BLANK = " \t\r\n\f\v\u00a0\u3000"
_BINARY = "+-*±∓×÷"
_RELATIONS = "=<>≤≥≠≈≡≅~≃∝≪≫≐≲≳≺≻→←↔⇒⇐⇔↦⇌∈∉∋⊂⊃⊆⊇⊈"
_OPENING = "([{⟨⌊⌈|‖,;:，；：、（"
_CLOSING = ")]}⟩⌋⌉|‖,.;:!?%′°，。；：、）"
_AFTER_ALL = ("!", "′")  # these belong to all of what stands before them
# With one of these in it, the upper or lower half of a fraction needs brackets.
_COMPOUND = " \n·/,;⊕⊗∪∩∧∨∘⋆" + _BINARY + _RELATIONS
_DIGITS = "0123456789."
# Typed as a character of its own, but the same sign.
_SAME = {"−": "-", "⋅": "·", "∗": "*"}

_RAISED = dict(zip("0123456789+-=()ni", "⁰¹²³⁴⁵⁶⁷⁸⁹⁺⁻⁼⁽⁾ⁿⁱ"))
_LOWERED = dict(zip("0123456789+-=()", "₀₁₂₃₄₅₆₇₈₉₊₋₌₍₎"))
_LONGEST_SCRIPT = 20
_DEEPEST = 60
# More characters than this are no formula to read on a small screen.
_LONGEST = 10000


class _TooDeep(Exception):
    """Nested beyond any real formula."""


# A piece of a formula: its kind, its text, and its HTML. Kinds: "atom",
# "script" (raised or lowered), "relation", "binary", "space", "break",
# "word" (sin, ∑: a space follows), "fraction" and "root", which may need
# brackets, depending on their neighbours.
_Item = tuple[str, str, str]


def _atom(text: str, kind: str = "atom") -> _Item:
    return kind, text, text.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;")


def _symbol(char: str) -> _Item:
    if char in _BINARY:
        return _atom(char, "binary")
    if char in _RELATIONS:
        return _atom(char, "relation")
    return _atom(char, "word" if char in _BIG else "atom")


def _bracketed(text: str) -> bool:
    """Whether one pair of brackets holds all of it."""

    if not (text.startswith("(") and text.endswith(")")):
        return False
    depth = 0
    for index, char in enumerate(text):
        depth += (char == "(") - (char == ")")
        if depth == 0:
            return index == len(text) - 1
    return False


def _one_thing(items: list[_Item]) -> bool:
    """A number, or one letter or word with what is raised or lowered on it."""

    return all(item[0] == "script" for item in items[1:]) or all(
        char in _DIGITS for item in items for char in item[1])


def _half(items: list[_Item], lower: bool) -> _Item:
    """One half of a fraction, in brackets where a/b would be misread."""

    kind, text, markup = _joined(items)
    if _bracketed(text) or not any(char in _COMPOUND for char in text) and (not lower or _one_thing(items)):
        return kind, text, markup
    return kind, "(" + text + ")", "(" + markup + ")"


def _joined(items: list[_Item], tight: bool = False) -> _Item:
    """One atom of them all. ``tight``: no spaces around operators."""

    text = markup = ""
    solid = ""  # the last character that is no space
    pending = False  # a space, if something follows "sin" or "∑"

    def touches(at: int) -> bool:
        if at >= len(items):
            return False
        kind, following, _ = items[at]
        if kind in ("relation", "binary", "space", "break"):
            return False
        return kind != "atom" or following[:1] in _AFTER_ALL or following[:1] not in _CLOSING + " \n"

    for at, (kind, piece, source) in enumerate(items):
        if not piece:
            continue
        last = text[-1:]
        attached = last != "" and not pending and last not in " \n" + _OPENING + _BINARY + _RELATIONS
        if kind == "space":
            pending = False
            if last not in ("", " ", "\n"):
                text, markup = text + " ", markup + " "
            continue
        if kind in ("relation", "binary") and not tight:
            pending = False
            if kind == "relation" or attached or last == " " and solid not in _OPENING + _BINARY + _RELATIONS:
                if last not in ("", " ", "\n"):
                    piece, source = " " + piece, " " + source
                piece, source = piece + " ", source + " "
            text, markup, solid = text + piece, markup + source, piece.rstrip(" ")[-1:]
            continue
        if kind in ("fraction", "root"):
            digits = kind == "fraction" and all(char in _DIGITS + "/" for char in piece)
            if digits and last != "" and last in _DIGITS and not tight:
                piece, source = " " + piece, " " + source  # 2 1/2
            # The degree of a root would read as raised: 2(³√x), not 2³√x.
            elif touches(at + 1) or attached and (kind == "fraction" or piece[0] != "√"):
                piece, source = "(" + piece + ")", "(" + source + ")"
        if pending and kind != "script":
            pending = False
            if piece[:1] not in _CLOSING + " ·/" and (kind != "atom" or piece[:1] not in "([{"):
                piece, source = " " + piece, " " + source
        if kind == "word":
            if attached and piece not in _BIG:
                piece, source = " " + piece, " " + source
            pending = not tight
        text, markup, solid = text + piece, markup + source, piece.rstrip(" ")[-1:] or solid
    return "atom", text, markup


def _script(kind: str, items: list[_Item]) -> _Item:
    """Raised (kind "sup") or lowered ("sub") text."""

    text = _joined(items, tight=True)[1].replace("\n", " ").strip(" ")
    if not text:
        return _atom("")
    if kind == "sup":
        if all(char == "′" for char in text):
            return _atom(text)
        if text in ("∘", "°"):
            return _atom("°")
    table = _RAISED if kind == "sup" else _LOWERED
    if all(char in table for char in text):
        flat = "".join(table[char] for char in text)
    else:
        flat = ("^" if kind == "sup" else "_") + (text if len(text) == 1 else "(" + text + ")")
    if len(text) > _LONGEST_SCRIPT:
        return "script", flat, _atom(flat)[2]
    return "script", flat, f"<{kind}>{_atom(text)[2]}</{kind}>"


class _Parser:
    def __init__(self, source: str, depth: int = 0) -> None:
        self.source = source
        self.at = 0
        self.depth = depth

    def char(self) -> str:
        return self.source[self.at:self.at + 1]

    def skip_blanks(self) -> None:
        while self.char() and self.char() in _BLANK:
            self.at += 1

    def command(self) -> str:
        """The name after a backslash; one character if it is no letter."""

        self.at += 1
        start = self.at
        while "a" <= self.char() <= "z" or "A" <= self.char() <= "Z":
            self.at += 1
        if self.at == start:
            self.at += 1
            return self.source[start:self.at]
        name = self.source[start:self.at]
        if name in _WITH_STAR and self.char() == "*":
            self.at += 1
        return name

    def raw(self) -> str:
        """The next argument as it is written."""

        self.skip_blanks()
        if self.char() != "{":
            self.at += 1
            return self.source[self.at - 1:self.at]
        depth, start = 0, self.at + 1
        while self.char():
            char = self.char()
            self.at += 2 if char == "\\" else 1
            depth += (char == "{") - (char == "}")
            if depth == 0:
                return self.source[start:self.at - 1]
        return self.source[start:]

    def option(self) -> str:
        """What stands in [ ] next, if anything."""

        if self.char() != "[":
            return ""
        end = self.source.find("]", self.at)
        if end < 0:
            return ""
        found = self.source[self.at + 1:end]
        self.at = end + 1
        return found

    def deeper(self) -> None:
        self.depth += 1
        if self.depth > _DEEPEST:
            raise _TooDeep()

    def argument(self) -> list[_Item]:
        self.skip_blanks()
        if self.char() == "{":
            self.at += 1
            return self.sequence("}")
        if self.char() in ("}", "&", ""):
            return []
        # Without braces they nest as well: \sqrt\sqrt\sqrt x.
        self.deeper()
        items = self.next()
        self.depth -= 1
        return items

    def words(self) -> str:
        """The next argument as text, where spaces count."""

        def plain(match: re.Match[str]) -> str:
            name = match.group(1) or ""
            return name if name and not re.match("[A-Za-z]", name) else _SYMBOLS.get(name, "")

        text = re.sub(r"\\([A-Za-z]+|[\s\S])|[{}$]", plain, self.raw())
        return re.sub("[" + _BLANK + "~]+", " ", text)

    def sequence(self, until: str) -> list[_Item]:
        """Up to the closing "}" (then past it), the end of a "cell" of an
        array (then in front of what ends it), or the "end" of it all."""

        self.deeper()
        items: list[_Item] = []
        while self.char():
            if self.char() == "}":
                self.at += 1
                if until == "}":
                    break
                continue
            if self.char() == "&":
                if until == "cell":
                    break
                self.at += 1
                continue
            if until == "cell" and re.match(r"\\(?:\\|cr(?![A-Za-z])|end(?![A-Za-z]))", self.source[self.at:self.at + 5]):
                break
            items.extend(self.next())
        self.depth -= 1
        return items

    def next(self) -> list[_Item]:
        char = self.char()
        if char == "\\":
            return self.run(self.command())
        self.at += 1
        if char == "{":
            return self.sequence("}")
        if char in _BLANK or char == "$":
            return []
        if char == "~":
            return [_atom(" ", "space")]
        if char == "'":
            return [_atom("′")]
        if char in ("^", "_"):
            return [_script("sup" if char == "^" else "sub", self.argument())]
        if char == "," and self.char() and self.char() in _BLANK:
            return [_atom(","), _atom(" ", "space")]
        return [_symbol(_SAME.get(char, char))]

    def run(self, name: str) -> list[_Item]:
        """What a command stands for."""

        if name in _SYMBOLS:
            return [_symbol(_SYMBOLS[name])]
        if name in _FUNCTIONS:
            return [_atom(name, "word")]
        if name in _IGNORED:
            if name in ("left", "right", "middle"):
                self.skip_blanks()
                if self.char() == ".":
                    self.at += 1
            return []
        if name in _SPACES or name in ("hspace", "vspace", "mspace"):
            if name not in _SPACES:
                self.raw()
            return [_atom(" ", "space")]
        if name in _WORDS:
            return [_atom(self.words())]
        if name in _FONTS:
            # \\mathrm{mm} is one word, not m times m.
            items = self.argument()
            return [_joined(items)] if all(item[0] == "atom" for item in items) else items
        if name == "textbf" or name in _BOLD:
            _, text, markup = _atom(self.words()) if name == "textbf" else _joined(self.argument())
            return [("atom", text, "<b>" + markup + "</b>")]
        if name == "underline":
            _, text, markup = _joined(self.argument())
            return [("atom", text, "<u>" + markup + "</u>")]
        if name in _IGNORED_WITH_ARGUMENT:
            self.raw()
            return []
        if name in _FRACTIONS:
            upper, lower = _half(self.argument(), False), _half(self.argument(), True)
            return [("fraction", upper[1] + "/" + lower[1], upper[2] + "/" + lower[2])]
        if name == "sqrt":
            return self.root()
        if name in _ACCENTS:
            return self.accent(name)
        if name == "begin":
            return self.table(self.raw().replace("*", ""))
        if name in ("\\", "cr", "newline"):
            self.option()
            return [("break", "\n", "<br>")]
        if name in ("multicolumn", "multirow"):
            self.raw()
            self.raw()
            return []
        if name == "operatorname":
            _, text, markup = _joined(self.argument())
            return [("word", text, markup)]
        if name == "mathbb":
            _, text, _ = _joined(self.argument())
            return [_atom("".join(_BLACKBOARD.get(char, char) for char in text))]
        if name in ("overset", "stackrel", "underset"):
            above = self.argument()
            return [*self.argument(), _script("sub" if name == "underset" else "sup", above)]
        if name in ("xrightarrow", "xleftarrow"):
            self.option()
            arrow = _symbol("→" if name == "xrightarrow" else "←")
            return [("atom", arrow[1], arrow[2]), _script("sup", self.argument())]
        if name in ("binom", "dbinom", "tbinom"):
            upper, lower = _joined(self.argument(), tight=True), _joined(self.argument(), tight=True)
            return [("atom", f"C({upper[1]},{lower[1]})", f"C({upper[2]},{lower[2]})")]
        if name in ("mod", "bmod", "pmod"):
            space, word = _atom(" ", "space"), _atom("mod")
            if name != "pmod":
                return [space, word, space]
            return [space, _atom("("), word, space, *self.argument(), _atom(")")]
        if name == "not":
            following = self.argument()
            if not following:
                return []
            kind, text, _ = following[0]
            return [_atom(unicodedata.normalize("NFC", text + "\u0338"), kind), *following[1:]]
        if name == "tag":
            return [_atom(" ", "space"), _atom("(" + self.words() + ")")]
        if name in (",", ";", ":", ">", " ", "\n", "\t"):
            return [_atom(" ", "space")]
        if name in ("", "!", "-", "/", "(", ")", "[", "]"):
            return []
        # A sign like \% or \{, or a command nobody here knows: its name.
        return [_atom("‖" if name == "|" else name)]

    def root(self) -> list[_Item]:
        self.skip_blanks()
        degree = self.option()
        inside = self.argument()
        _, text, markup = _joined(inside)
        if not _bracketed(text) and (not _one_thing(inside) or any(char in _COMPOUND for char in text)):
            text, markup = "(" + text + ")", "(" + markup + ")"
        _, raised, raised_markup = _script("sup", _Parser(degree, self.depth).sequence("end"))
        return [("root", raised + "√" + text, raised_markup + "√" + markup)]

    def accent(self, name: str) -> list[_Item]:
        items = self.argument()
        if not items:
            return []
        mark, text = _ACCENTS[name], items[0][1]
        if len(text) == 1 and all(item[0] == "script" for item in items[1:]):
            return [_atom(unicodedata.normalize("NFC", text + mark)), *items[1:]]
        _, text, markup = _joined(items)
        if name in ("bar", "overline") and _PLAIN.fullmatch(text):
            return [_atom("".join(char + "\u0305" for char in text))]
        # No character does this over several: say it, for the mark can
        # change what is meant (the negation of A + B, the vector AB).
        name = _SAID.get(name, name)
        if _bracketed(text):
            return [("word", name + text, name + markup)]
        return [("word", f"{name}({text})", f"{name}({markup})")]

    def table(self, name: str) -> list[_Item]:
        self.option()
        if name in _WITH_COLUMNS:
            self.raw()
        rows: list[list[list[_Item]]] = []
        row: list[list[_Item]] = []
        while True:
            row.append(self.sequence("cell"))
            if self.char() == "&":
                self.at += 1
                continue
            rows.append(row)
            row = []
            if not self.char():
                break
            command = self.command()
            if command == "end":
                self.raw()
                break
            self.option()
        brackets = _MATRICES.get(name)
        between = " | " if name in ("array", "tabular") else " " if brackets or name == "cases" else ""
        lines: list[_Item] = []
        for row in rows:
            if between:
                cells = [_joined(cell) for cell in row]
                line = ("atom", between.join(cell[1] for cell in cells), between.join(cell[2] for cell in cells))
                empty = not any(cell[1].strip(" ") for cell in cells)
            else:
                line = _joined([item for cell in row for item in cell])
                empty = not line[1].strip(" ")
            if not empty:
                lines.append(line)
        if not lines:
            return []
        text = ("; " if brackets else "\n").join(line[1] for line in lines)
        markup = ("; " if brackets else "<br>").join(line[2] for line in lines)
        if brackets:
            return [("atom", brackets[0] + text + brackets[1], brackets[0] + markup + brackets[1])]
        if len(lines) == 1:
            return [("atom", text, markup)]
        return [("break", "\n", "<br>"), ("atom", text, markup), ("break", "\n", "<br>")]


# Anki's MathJax, and the older LaTeX in its three forms.
_OPENED = re.compile(r"\\\(|\\\[|\[\$\]|\[\$\$\]|\[latex\]")
_CLOSED_BY = {"\\(": "\\)", "\\[": "\\]", "[$]": "[/$]", "[$$]": "[/$$]", "[latex]": "[/latex]"}
_AFTER_LABEL = re.compile(r"(?:^|[\s>;])[A-Z][.．、:：]\Z")
_ENTITY = re.compile(r"&(?:#[0-9]+|#[xX][0-9a-fA-F]+|[a-zA-Z][a-zA-Z0-9]*);")


def formula_spans(source: str) -> list[tuple[int, int, str]]:
    """Where each formula starts and ends, and what opens it."""

    spans: list[tuple[int, int, str]] = []
    unclosed: set[str] = set()  # not looked for again
    opened = _OPENED.search(source)
    while opened:
        after, kind = opened.end(), opened.group(0)
        if kind not in unclosed:
            end = source.find(_CLOSED_BY[kind], after)
            if end < 0:
                unclosed.add(kind)
            else:
                after = end + len(_CLOSED_BY[kind])
                spans.append((opened.start(), after, kind))
        opened = _OPENED.search(source, after)
    return spans


def has_formula(source: str) -> bool:
    return bool(formula_spans(source))


def replace_formulas(source: str, replacement: Callable[[int, int, str], str]) -> str:
    """The source with something else for each formula, told by its span."""

    pieces, cursor = [], 0
    for start, end, kind in formula_spans(source):
        pieces += source[cursor:start], replacement(start, end, kind)
        cursor = end
    return "".join(pieces) + source[cursor:]


def _entity(match: re.Match[str]) -> str:
    text = html.unescape(match.group(0))
    # Nobody's name: the sign itself, not the "&" between two columns.
    return "\\" + text if text == match.group(0) and len(text) > 3 else text


def _formula(source: str) -> str | None:
    """The HTML for what stands between the delimiters, if it can be read."""

    if len(source) > _LONGEST:
        return None
    source = re.sub(r"<\s*/?\s*(?:br|div|p)\b[^>]*>", " ", source, flags=re.IGNORECASE)
    source = _ENTITY.sub(_entity, re.sub(r"<[a-zA-Z/!][^>]*>", "", source))
    try:
        return _joined(_Parser(source).sequence("end"))[2].strip(" ")
    except _TooDeep:
        return None


def formulas_to_html(source: str) -> str:
    """The HTML with each formula replaced by HTML for the same in plain
    characters."""

    def replacement(start: int, end: int, kind: str) -> str:
        markup = _formula(source[start + len(kind):end - len(_CLOSED_BY[kind])])
        if markup is None:
            return source[start:end]
        # Anki gives this kind a line of its own; at least keep it apart.
        if kind == "\\[":
            return " " + markup + " "
        # "B.\\(M_u\\)" is an option, "B.M" could be an abbreviation.
        return " " + markup if _AFTER_LABEL.search(source[max(0, start - 3):start]) else markup

    return replace_formulas(source, replacement)
