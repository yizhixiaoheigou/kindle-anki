/*
 * Browser port of the desktop converter pipeline (tools/kindle_anki_importer.py
 * + kindle_apkg.py + kindle_cards.py + kindle_bundle.py). The conversion runs
 * entirely inside the visitor's browser; the Kindle plugin never unpacks Anki
 * files, it only receives the finished kindle-anki zip produced here.
 *
 * The port mirrors the Python behaviour card for card so the same .apkg
 * converts to the same pack JSON on both paths; tests/test_kindle_web_converter.py
 * pins this against the Python importer.
 */
(function (root, factory) {
    "use strict";
    var apkg = (typeof module !== "undefined" && module.exports)
        ? require("./apkg.js")
        : root.KindleApkg;
    var api = factory(apkg);
    if (typeof module !== "undefined" && module.exports) {
        module.exports = api;
    } else {
        root.KindleAnkiConvert = api;
    }
})(typeof self !== "undefined" ? self : this, function (K) {
    "use strict";

    var FORMAT_NAME = "kindle-anki";
    var FORMAT_VERSION = 1;
    var PACK_SUFFIX = ".kindle-anki.json";
    var ZIP_SUFFIX = ".kindle-anki.zip";
    var MEDIA_SUFFIX = ".kindle-anki.media";
    var MAX_OPTIONS = 64;
    var MAX_CARDS = 100000;
    var MAX_IMAGES_PER_CARD = 8;

    function AnkiError(message) {
        var error = new Error(message);
        error.name = "AnkiError";
        return error;
    }
    function PackageError(message) {
        var error = new Error(message);
        error.name = "KindlePackageError";
        return error;
    }

    // ------------------------------------------------------------------
    // Character references (html.unescape subset)
    // ------------------------------------------------------------------

    var ENTITIES = {
        amp: "&", lt: "<", gt: ">", quot: "\"", apos: "'", nbsp: "\u00a0",
        iexcl: "\u00a1", cent: "\u00a2", pound: "\u00a3", curren: "\u00a4",
        yen: "\u00a5", brvbar: "\u00a6", sect: "\u00a7", uml: "\u00a8",
        copy: "\u00a9", ordf: "\u00aa", laquo: "\u00ab", not: "\u00ac",
        shy: "\u00ad", reg: "\u00ae", macr: "\u00af", deg: "\u00b0",
        plusmn: "\u00b1", sup2: "\u00b2", sup3: "\u00b3", acute: "\u00b4",
        micro: "\u00b5", para: "\u00b6", middot: "\u00b7", cedil: "\u00b8",
        sup1: "\u00b9", ordm: "\u00ba", raquo: "\u00bb", frac14: "\u00bc",
        frac12: "\u00bd", frac34: "\u00be", iquest: "\u00bf",
        Agrave: "\u00c0", Aacute: "\u00c1", Acirc: "\u00c2", Atilde: "\u00c3",
        Auml: "\u00c4", Aring: "\u00c5", AElig: "\u00c6", Ccedil: "\u00c7",
        Egrave: "\u00c8", Eacute: "\u00c9", Ecirc: "\u00ca", Euml: "\u00cb",
        Igrave: "\u00cc", Iacute: "\u00cd", Icirc: "\u00ce", Iuml: "\u00cf",
        ETH: "\u00d0", Ntilde: "\u00d1", Ograve: "\u00d2", Oacute: "\u00d3",
        Ocirc: "\u00d4", Otilde: "\u00d5", Ouml: "\u00d6", times: "\u00d7",
        Oslash: "\u00d8", Ugrave: "\u00d9", Uacute: "\u00da", Ucirc: "\u00db",
        Uuml: "\u00dc", Yacute: "\u00dd", THORN: "\u00de", szlig: "\u00df",
        agrave: "\u00e0", aacute: "\u00e1", acirc: "\u00e2", atilde: "\u00e3",
        auml: "\u00e4", aring: "\u00e5", aelig: "\u00e6", ccedil: "\u00e7",
        egrave: "\u00e8", eacute: "\u00e9", ecirc: "\u00ea", euml: "\u00eb",
        igrave: "\u00ec", iacute: "\u00ed", icirc: "\u00ee", iuml: "\u00ef",
        eth: "\u00f0", ntilde: "\u00f1", ograve: "\u00f2", oacute: "\u00f3",
        ocirc: "\u00f4", otilde: "\u00f5", ouml: "\u00f6", divide: "\u00f7",
        oslash: "\u00f8", ugrave: "\u00f9", uacute: "\u00fa", ucirc: "\u00fb",
        uuml: "\u00fc", yacute: "\u00fd", thorn: "\u00fe", yuml: "\u00ff",
        OElig: "\u0152", oelig: "\u0153", Scaron: "\u0160", scaron: "\u0161",
        Yuml: "\u0178", fnof: "\u0192", circ: "\u02c6", tilde: "\u02dc",
        ensp: "\u2002", emsp: "\u2003", thinsp: "\u2009", zwnj: "\u200c",
        zwj: "\u200d", lrm: "\u200e", rlm: "\u200f", ndash: "\u2013",
        mdash: "\u2014", lsquo: "\u2018", rsquo: "\u2019", sbquo: "\u201a",
        ldquo: "\u201c", rdquo: "\u201d", bdquo: "\u201e", dagger: "\u2020",
        Dagger: "\u2021", bull: "\u2022", hellip: "\u2026", permil: "\u2030",
        prime: "\u2032", Prime: "\u2033", lsaquo: "\u2039", rsaquo: "\u203a",
        oline: "\u203e", frasl: "\u2044", euro: "\u20ac", image: "\u2111",
        weierp: "\u2118", real: "\u211c", trade: "\u2122", alefsym: "\u2135",
        larr: "\u2190", uarr: "\u2191", rarr: "\u2192", darr: "\u2193",
        harr: "\u2194", crarr: "\u21b5", lArr: "\u21d0", uArr: "\u21d1",
        rArr: "\u21d2", dArr: "\u21d3", hArr: "\u21d4", forall: "\u2200",
        part: "\u2202", exist: "\u2203", empty: "\u2205", nabla: "\u2207",
        isin: "\u2208", notin: "\u2209", ni: "\u220b", prod: "\u220f",
        sum: "\u2211", minus: "\u2212", lowast: "\u2217", radic: "\u221a",
        prop: "\u221d", infin: "\u221e", ang: "\u2220", and: "\u2227",
        or: "\u2228", cap: "\u2229", cup: "\u222a", int: "\u222b",
        there4: "\u2234", sim: "\u223c", cong: "\u2245", asymp: "\u2248",
        ne: "\u2260", equiv: "\u2261", le: "\u2264", ge: "\u2265",
        sub: "\u2282", sup: "\u2283", nsub: "\u2284", sube: "\u2286",
        supe: "\u2287", oplus: "\u2295", otimes: "\u2297", perp: "\u22a5",
        sdot: "\u22c5", lceil: "\u2308", rceil: "\u2309", lfloor: "\u230a",
        rfloor: "\u230b", lang: "\u2329", rang: "\u232a", loz: "\u25ca",
        spades: "\u2660", clubs: "\u2663", hearts: "\u2665", diams: "\u2666",
        alpha: "\u03b1", beta: "\u03b2", gamma: "\u03b3", delta: "\u03b4",
        epsilon: "\u03b5", zeta: "\u03b6", eta: "\u03b7", theta: "\u03b8",
        iota: "\u03b9", kappa: "\u03ba", lambda: "\u03bb", mu: "\u03bc",
        nu: "\u03bd", xi: "\u03be", omicron: "\u03bf", pi: "\u03c0",
        rho: "\u03c1", sigmaf: "\u03c2", sigma: "\u03c3", tau: "\u03c4",
        upsilon: "\u03c5", phi: "\u03c6", chi: "\u03c7", psi: "\u03c8",
        omega: "\u03c9", Alpha: "\u0391", Beta: "\u0392", Gamma: "\u0393",
        Delta: "\u0394", Theta: "\u0398", Lambda: "\u039b", Pi: "\u03a0",
        Sigma: "\u03a3", Phi: "\u03a6", Psi: "\u03a8", Omega: "\u03a9",
    };

    function decodeEntities(value) {
        return value.replace(/&(#[0-9]+|#[xX][0-9a-fA-F]+|[a-zA-Z][a-zA-Z0-9]*);/g,
            function (whole, body) {
                if (body.charAt(0) === "#") {
                    var code = body.charAt(1) === "x" || body.charAt(1) === "X"
                        ? parseInt(body.slice(2), 16)
                        : parseInt(body.slice(1), 10);
                    if (!isFinite(code) || code < 0 || code > 0x10FFFF) {
                        return "\uFFFD";
                    }
                    try {
                        return String.fromCodePoint(code);
                    } catch (range) {
                        return "\uFFFD";
                    }
                }
                return body in ENTITIES ? ENTITIES[body] : whole;
            });
    }

    // ------------------------------------------------------------------
    // HTML -> plain text (port of the Python HTMLParser extractor)
    // ------------------------------------------------------------------

    var BLOCK_TAGS = {};
    "address article aside blockquote div dl fieldset footer form h1 h2 h3 h4 h5 h6 header hr li main nav ol p pre section table td th tr ul"
        .split(" ").forEach(function (tag) { BLOCK_TAGS[tag] = true; });

    function tagEnd(source, start) {
        // Returns [indexAfterGt, selfClosing], honouring quoted attributes.
        var quote = null;
        for (var i = start; i < source.length; i++) {
            var ch = source.charAt(i);
            if (quote) {
                if (ch === quote) quote = null;
            } else if (ch === "\"" || ch === "'") {
                quote = ch;
            } else if (ch === ">") {
                return [i + 1, source.charAt(i - 1) === "/"];
            }
        }
        return [source.length, false];
    }

    var TAG_NAME = /^<\/?([a-zA-Z][^\s/>]*)/;

    // Raised and lowered text. Characters that every font has are used
    // directly, so "10<sup>-3</sup>" is right on an option button too; anything
    // else is written "x^(a+b)" or "f_(ck)" and marked, and the card screen
    // draws it raised or lowered. Port of _script_text.
    function scriptTable(from, to) {
        var table = Object.create(null);
        for (var i = 0; i < from.length; i++) {
            table[from.charAt(i)] = to.charAt(i);
        }
        return table;
    }
    var SUPERSCRIPT = scriptTable("0123456789+-\u2212\u2013=()ni", "⁰¹²³⁴⁵⁶⁷⁸⁹⁺⁻⁻⁻⁼⁽⁾ⁿⁱ");
    var SUBSCRIPT = scriptTable("0123456789+-\u2212\u2013=()", "₀₁₂₃₄₅₆₇₈₉₊₋₋₋₌₍₎");
    var RAISED_AS_IS = /^(?:st|nd|rd|th|TM|[®©™°′″*]+|[\[(（〔【].*[\])）〕】])$/;
    var MAX_SCRIPT = 20;

    function scriptText(kind, content) {
        var chars = Array.from(content);
        if (!chars.length || chars.length > MAX_SCRIPT || content.indexOf("\n") >= 0) {
            return [content, null];
        }
        if (kind === "sup" && (content === "o" || content === "O" || content === "○")) {
            return ["°", null];
        }
        var table = kind === "sup" ? SUPERSCRIPT : SUBSCRIPT;
        if (chars.every(function (char) { return char in table; })) {
            return [chars.map(function (char) { return table[char]; }).join(""), null];
        }
        if (kind === "sup" && RAISED_AS_IS.test(content)) {
            return [content, "sup"];
        }
        return [(kind === "sup" ? "^" : "_") + (chars.length === 1 ? content : "(" + content + ")"), kind];
    }

    // What a deck's author made stand out: bold, underlined, coloured or
    // highlighted. E-ink has no colours, so all of it becomes bold.
    function wordSet(words) {
        var set = Object.create(null);
        words.split(" ").forEach(function (word) { set[word] = true; });
        return set;
    }
    var STYLE_TAGS = wordSet("b strong u ins mark font span em i a div p");
    var BOLD_TAGS = wordSet("b strong u ins mark");
    var PLAIN_COLOURS = wordSet("black white gray grey silver dimgray dimgrey darkgray darkgrey " +
        "lightgray lightgrey gainsboro whitesmoke snow ivory inherit initial unset revert " +
        "currentcolor transparent none windowtext canvastext window");
    // Text pasted from a web page brings its near-black; only a real colour
    // counts.
    var COLOUR_SPREAD = 60;

    // ------------------------------------------------------------------
    // Formulas -> plain characters (port of tools/kindle_math.py; the reasons
    // are told there)
    // ------------------------------------------------------------------

    function wordTable(pairs) {
        var table = Object.create(null);
        for (var i = 0; i + 1 < pairs.length; i += 2) {
            table[pairs[i]] = pairs[i + 1];
        }
        return table;
    }

    var SYMBOLS = wordTable((
        "alpha α beta β gamma γ delta δ epsilon ε varepsilon ε zeta ζ eta η theta θ vartheta θ iota ι " +
        "kappa κ lambda λ mu μ nu ν xi ξ omicron ο pi π varpi π rho ρ varrho ρ sigma σ varsigma ς tau τ " +
        "upsilon υ phi φ varphi φ chi χ psi ψ omega ω Gamma Γ Delta Δ Theta Θ Lambda Λ Xi Ξ Pi Π Sigma Σ " +
        "Upsilon Υ Phi Φ Psi Ψ Omega Ω times × div ÷ pm ± mp ∓ cdot · centerdot · ast * star ⋆ bullet • " +
        "circ ∘ degree ° oplus ⊕ otimes ⊗ leq ≤ le ≤ leqslant ≤ geq ≥ ge ≥ geqslant ≥ lt < gt > neq ≠ ne ≠ " +
        "approx ≈ approxeq ≈ thickapprox ≈ equiv ≡ cong ≅ sim ~ thicksim ~ simeq ≃ propto ∝ ll ≪ gg ≫ " +
        "doteq ≐ leqq ≤ geqq ≥ lesssim ≲ gtrsim ≳ prec ≺ succ ≻ rightarrow → to → longrightarrow → " +
        "leftarrow ← gets ← longleftarrow ← leftrightarrow ↔ longleftrightarrow ↔ Rightarrow ⇒ " +
        "Longrightarrow ⇒ implies ⇒ Leftarrow ⇐ Longleftarrow ⇐ impliedby ⇐ Leftrightarrow ⇔ " +
        "Longleftrightarrow ⇔ iff ⇔ uparrow ↑ downarrow ↓ updownarrow ↕ mapsto ↦ nearrow ↗ searrow ↘ " +
        "rightleftharpoons ⇌ in ∈ notin ∉ ni ∋ subset ⊂ supset ⊃ subseteq ⊆ supseteq ⊇ nsubseteq ⊈ cup ∪ " +
        "cap ∩ setminus \\ emptyset ∅ varnothing ∅ forall ∀ exists ∃ nexists ∄ neg ¬ lnot ¬ land ∧ wedge ∧ " +
        "lor ∨ vee ∨ therefore ∴ because ∵ infty ∞ partial ∂ nabla ∇ hbar ℏ ell ℓ Re ℜ Im ℑ aleph ℵ angle ∠ " +
        "measuredangle ∠ perp ⊥ parallel ∥ mid | nmid ∤ triangle △ square □ Box □ blacksquare ■ diamond ◇ " +
        "checkmark ✓ prime ′ dagger † ddagger ‡ surd √ backslash \\ ldots … dots … cdots ⋯ dotsb ⋯ dotsc … " +
        "vdots ⋮ ddots ⋱ langle ⟨ rangle ⟩ lfloor ⌊ rfloor ⌋ lceil ⌈ rceil ⌉ lbrace { rbrace } lbrack [ " +
        "rbrack ] vert | lvert | rvert | Vert ‖ lVert ‖ rVert ‖ colon : sum ∑ prod ∏ coprod ∐ int ∫ iint ∬ " +
        "iiint ∭ oint ∮ bigcup ⋃ bigcap ⋂ bigoplus ⊕ bigvee ⋁ bigwedge ⋀ S § P ¶ pounds £ yen ¥ euro € " +
        "copyright © textdegree ° textmu μ textpm ± texttimes × diameter ⌀ smile ⌣ frown ⌢ top ⊤ bot ⊥ " +
        "vdash ⊢ models ⊨"
    ).split(" "));
    var BIG = "∑∏∐∫∬∭∮⋃⋂⋁⋀";
    var BLACKBOARD = wordTable("N ℕ R ℝ Z ℤ Q ℚ C ℂ P ℙ H ℍ E 𝔼".split(" "));
    var FUNCTIONS = wordSet("sin cos tan cot sec csc arcsin arccos arctan sinh cosh tanh coth log ln lg exp max min sup inf lim " +
        "limsup liminf det dim ker deg gcd arg Pr hom");
    var ACCENTS = {
        bar: "\u0304", overline: "\u0304", hat: "\u0302", widehat: "\u0302", tilde: "\u0303",
        widetilde: "\u0303", dot: "\u0307", ddot: "\u0308", vec: "\u20d7", overrightarrow: "\u20d7",
        acute: "\u0301", grave: "\u0300", check: "\u030c", breve: "\u0306",
    };
    var FRACTIONS = wordSet("frac dfrac tfrac cfrac");
    var FONTS = wordSet("mathrm mathit mathsf mathtt mathcal mathscr mathfrak mathnormal");
    var BOLD_MATH = wordSet("mathbf boldsymbol bm pmb");
    var WORDS = wordSet("text textrm textnormal mbox hbox textsf texttt textit textup emph");
    var SPACES = wordSet("quad qquad enspace thinspace medspace thickspace space nbsp");
    var IGNORED = wordSet(
        "boxed cancel bcancel xcancel overbrace " +
        "underbrace ce displaystyle textstyle scriptstyle scriptscriptstyle limits nolimits left right middle " +
        "big Big bigg Bigg bigl bigr bigm Bigl Bigr Bigm biggl biggr Biggl Biggr rm it bf sf tt cal nonumber " +
        "notag hline hfill strut mathstrut allowbreak nobreak relax small large normalsize centering"
    );
    var IGNORED_WITH_ARGUMENT = wordSet("color textcolor label cline phantom hphantom vphantom end");
    var MATRICES = wordTable("matrix [] smallmatrix [] bmatrix [] pmatrix () Bmatrix {} vmatrix || Vmatrix ‖‖".split(" "));
    var WITH_COLUMNS = wordSet("array tabular alignat alignedat");
    var WITH_STAR = wordSet("operatorname tag hspace vspace");

    var BLANK = " \t\r\n\f\u000b\u00a0\u3000";
    var BINARY = "+-*±∓×÷";
    var RELATIONS = "=<>≤≥≠≈≡≅~≃∝≪≫≐≲≳≺≻→←↔⇒⇐⇔↦⇌∈∉∋⊂⊃⊆⊇⊈";
    var OPENING = "([{⟨⌊⌈|‖,;:，；：、（";
    var CLOSING = ")]}⟩⌋⌉|‖,.;:!?%′°，。；：、）";
    var COMPOUND = " \n·/,;" + BINARY + RELATIONS;
    var DIGITS = "0123456789.";
    var RAISED = scriptTable("0123456789+-=()ni", "⁰¹²³⁴⁵⁶⁷⁸⁹⁺⁻⁼⁽⁾ⁿⁱ");
    var LOWERED = scriptTable("0123456789+-=()", "₀₁₂₃₄₅₆₇₈₉₊₋₌₍₎");
    var DEEPEST = 30;

    // Pieces of a formula are [kind, text, HTML].
    function atom(text, kind) {
        return [kind || "atom", text, text.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;")];
    }

    function symbol(char) {
        if (BINARY.indexOf(char) >= 0) {
            return atom(char, "binary");
        }
        if (RELATIONS.indexOf(char) >= 0) {
            return atom(char, "relation");
        }
        return atom(char, BIG.indexOf(char) >= 0 ? "word" : "atom");
    }

    // Whether all characters of `text` are among `chars`, or one of them is.
    function allIn(text, chars) {
        return Array.from(text).every(function (char) { return chars.indexOf(char) >= 0; });
    }
    function anyIn(text, chars) {
        return Array.from(text).some(function (char) { return chars.indexOf(char) >= 0; });
    }
    function trimSpaces(text) {
        return text.replace(/^ +| +$/g, "");
    }
    function firstOf(text) {
        return Array.from(text.slice(0, 2))[0] || "";
    }
    function lastOf(text) {
        var end = Array.from(text.slice(-2));
        return end[end.length - 1] || "";
    }

    function bracketed(text) {
        if (text.charAt(0) !== "(" || text.charAt(text.length - 1) !== ")") {
            return false;
        }
        var depth = 0;
        for (var i = 0; i < text.length; i++) {
            depth += (text.charAt(i) === "(") - (text.charAt(i) === ")");
            if (depth === 0) {
                return i === text.length - 1;
            }
        }
        return false;
    }

    function isScript(item) { return item[0] === "script"; }
    function isAtom(item) { return item[0] === "atom"; }

    function oneThing(items) {
        return items.slice(1).every(isScript) || items.every(function (item) { return allIn(item[1], DIGITS); });
    }

    function half(items, lower) {
        var part = joined(items);
        if (bracketed(part[1]) || (!anyIn(part[1], COMPOUND) && (!lower || oneThing(items)))) {
            return part;
        }
        return [part[0], "(" + part[1] + ")", "(" + part[2] + ")"];
    }

    function joined(items, tight) {
        var text = "";
        var markup = "";
        var pending = false;
        var operators = BINARY + RELATIONS;

        function touches(at) {
            if (at >= items.length) {
                return false;
            }
            var kind = items[at][0];
            if (kind === "relation" || kind === "binary" || kind === "space" || kind === "break") {
                return false;
            }
            return kind !== "atom" || (items[at][1] !== "" && (CLOSING + " \n").indexOf(firstOf(items[at][1])) < 0);
        }

        items.forEach(function (item, at) {
            var kind = item[0], piece = item[1], source = item[2];
            if (!piece) {
                return;
            }
            var last = lastOf(text);
            var attached = last !== "" && !pending && (" \n" + OPENING + operators).indexOf(last) < 0;
            var apart = last === "" || last === " " || last === "\n";
            if (kind === "space") {
                pending = false;
                if (!apart) {
                    text += " ";
                    markup += " ";
                }
                return;
            }
            if ((kind === "relation" || kind === "binary") && !tight) {
                var before = lastOf(text.replace(/ +$/, ""));
                pending = false;
                if (kind === "relation" || attached ||
                        (last === " " && before !== "" && (OPENING + operators).indexOf(before) < 0)) {
                    if (!apart) {
                        piece = " " + piece;
                        source = " " + source;
                    }
                    piece += " ";
                    source += " ";
                }
                text += piece;
                markup += source;
                return;
            }
            if (kind === "fraction" || kind === "root") {
                if (kind === "fraction" && allIn(piece, DIGITS + "/") && last !== "" && DIGITS.indexOf(last) >= 0 && !tight) {
                    piece = " " + piece;
                    source = " " + source;
                } else if (touches(at + 1) || (attached && kind === "fraction")) {
                    piece = "(" + piece + ")";
                    source = "(" + source + ")";
                }
            }
            if (pending && kind !== "script") {
                pending = false;
                if ((CLOSING + " ").indexOf(firstOf(piece)) < 0 && (kind !== "atom" || "([{".indexOf(firstOf(piece)) < 0)) {
                    piece = " " + piece;
                    source = " " + source;
                }
            }
            if (kind === "word") {
                if (attached && BIG.indexOf(piece) < 0) {
                    piece = " " + piece;
                    source = " " + source;
                }
                pending = !tight;
            }
            text += piece;
            markup += source;
        });
        return ["atom", text, markup];
    }

    function script(kind, items) {
        var text = trimSpaces(joined(items, true)[1].replace(/\n/g, " "));
        if (!text) {
            return atom("");
        }
        if (kind === "sup") {
            if (/^′+$/.test(text)) {
                return atom(text);
            }
            if (text === "∘" || text === "°") {
                return atom("°");
            }
        }
        var table = kind === "sup" ? RAISED : LOWERED;
        var chars = Array.from(text);
        var flat;
        if (chars.every(function (char) { return char in table; })) {
            flat = chars.map(function (char) { return table[char]; }).join("");
        } else {
            flat = (kind === "sup" ? "^" : "_") + (chars.length === 1 ? text : "(" + text + ")");
        }
        if (chars.length > MAX_SCRIPT) {
            return ["script", flat, atom(flat)[2]];
        }
        return ["script", flat, "<" + kind + ">" + atom(text)[2] + "</" + kind + ">"];
    }

    function MathParser(source) {
        this.source = Array.from(source);
        this.at = 0;
        this.depth = 0;
    }

    MathParser.prototype = {
        char: function () { return this.source[this.at] || ""; },

        blank: function () { return this.char() !== "" && BLANK.indexOf(this.char()) >= 0; },

        skipBlanks: function () {
            while (this.blank()) {
                this.at += 1;
            }
        },

        command: function () {
            this.at += 1;
            var name = "";
            while (/^[A-Za-z]$/.test(this.char())) {
                name += this.char();
                this.at += 1;
            }
            if (!name) {
                name = this.char();
                this.at += 1;
                return name;
            }
            if (name in WITH_STAR && this.char() === "*") {
                this.at += 1;
            }
            return name;
        },

        raw: function () {
            this.skipBlanks();
            if (this.char() !== "{") {
                this.at += 1;
                return this.source[this.at - 1] || "";
            }
            var depth = 0;
            var start = this.at + 1;
            while (this.char()) {
                var char = this.char();
                this.at += char === "\\" ? 2 : 1;
                depth += (char === "{") - (char === "}");
                if (depth === 0) {
                    return this.source.slice(start, this.at - 1).join("");
                }
            }
            return this.source.slice(start).join("");
        },

        option: function () {
            if (this.char() !== "[") {
                return "";
            }
            var end = this.source.indexOf("]", this.at);
            if (end < 0) {
                return "";
            }
            var found = this.source.slice(this.at + 1, end).join("");
            this.at = end + 1;
            return found;
        },

        argument: function () {
            this.skipBlanks();
            if (this.char() === "{") {
                this.at += 1;
                return this.sequence("}");
            }
            if (this.char() === "}" || this.char() === "&" || this.char() === "") {
                return [];
            }
            return this.next();
        },

        words: function () {
            return this.raw().replace(/\\([A-Za-z]+|[\s\S])|[{}$]/g, function (whole, name) {
                return name && !/^[A-Za-z]/.test(name) ? name : SYMBOLS[name] || "";
            }).replace(/[ \t\r\n\f\u000b\u00a0\u3000~]+/g, " ");
        },

        sequence: function (until) {
            this.depth += 1;
            if (this.depth > DEEPEST) {
                throw new RangeError("too deep");
            }
            var items = [];
            while (this.char()) {
                if (this.char() === "}") {
                    this.at += 1;
                    if (until === "}") {
                        break;
                    }
                    continue;
                }
                if (this.char() === "&") {
                    if (until === "cell") {
                        break;
                    }
                    this.at += 1;
                    continue;
                }
                if (until === "cell" && this.char() === "\\" &&
                        /^\\(?:\\|cr(?![A-Za-z])|end(?![A-Za-z]))/.test(this.source.slice(this.at, this.at + 5).join(""))) {
                    break;
                }
                items.push.apply(items, this.next());
            }
            this.depth -= 1;
            return items;
        },

        next: function () {
            var char = this.char();
            if (char === "\\") {
                return this.run(this.command());
            }
            this.at += 1;
            if (char === "{") {
                return this.sequence("}");
            }
            if (BLANK.indexOf(char) >= 0 || char === "$") {
                return [];
            }
            if (char === "~") {
                return [atom(" ", "space")];
            }
            if (char === "'") {
                return [atom("′")];
            }
            if (char === "^" || char === "_") {
                return [script(char === "^" ? "sup" : "sub", this.argument())];
            }
            if (char === "," && this.blank()) {
                return [atom(","), atom(" ", "space")];
            }
            return [symbol(char)];
        },

        run: function (name) {
            var space = atom(" ", "space");
            var part, first, second;
            if (name in SYMBOLS) {
                return [symbol(SYMBOLS[name])];
            }
            if (name in FUNCTIONS) {
                return [atom(name, "word")];
            }
            if (name in IGNORED) {
                if (name === "left" || name === "right" || name === "middle") {
                    this.skipBlanks();
                    if (this.char() === ".") {
                        this.at += 1;
                    }
                }
                return [];
            }
            if (name in SPACES) {
                return [space];
            }
            if (name in WORDS) {
                return [atom(this.words())];
            }
            if (name in FONTS) {
                part = this.argument();
                return part.every(isAtom) ? [joined(part)] : part;
            }
            if (name === "textbf" || name in BOLD_MATH || name === "underline") {
                part = name === "textbf" ? atom(this.words()) : joined(this.argument());
                var tag = name === "underline" ? "u" : "b";
                return [["atom", part[1], "<" + tag + ">" + part[2] + "</" + tag + ">"]];
            }
            if (name in IGNORED_WITH_ARGUMENT) {
                this.raw();
                return [];
            }
            if (name in FRACTIONS) {
                first = half(this.argument(), false);
                second = half(this.argument(), true);
                return [["fraction", first[1] + "/" + second[1], first[2] + "/" + second[2]]];
            }
            if (Object.prototype.hasOwnProperty.call(ACCENTS, name)) {
                return this.accent(ACCENTS[name], name === "bar" || name === "overline");
            }
            switch (name) {
            case "hspace": case "vspace": case "mspace":
                this.raw();
                return [space];
            case "sqrt":
                return this.root();
            case "begin":
                return this.table(this.raw().replace(/\*/g, ""));
            case "\\": case "cr": case "newline":
                this.option();
                return [["break", "\n", "<br>"]];
            case "multicolumn": case "multirow":
                this.raw();
                this.raw();
                return [];
            case "operatorname":
                part = joined(this.argument());
                return [["word", part[1], part[2]]];
            case "mathbb":
                return [atom(Array.from(joined(this.argument())[1]).map(function (char) {
                    return BLACKBOARD[char] || char;
                }).join(""))];
            case "overset": case "stackrel": case "underset":
                first = this.argument();
                return this.argument().concat([script(name === "underset" ? "sub" : "sup", first)]);
            case "xrightarrow": case "xleftarrow":
                this.option();
                return [atom(name === "xrightarrow" ? "→" : "←"), script("sup", this.argument())];
            case "binom": case "dbinom": case "tbinom":
                first = joined(this.argument(), true);
                second = joined(this.argument(), true);
                return [["atom", "C(" + first[1] + "," + second[1] + ")", "C(" + first[2] + "," + second[2] + ")"]];
            case "mod": case "bmod":
                return [space, atom("mod"), space];
            case "pmod":
                return [space, atom("("), atom("mod"), space].concat(this.argument(), [atom(")")]);
            case "not":
                part = this.argument();
                return part.length ? [atom((part[0][1] + "\u0338").normalize("NFC"), part[0][0])].concat(part.slice(1)) : [];
            case "tag":
                return [space, atom("(" + this.words() + ")")];
            case ",": case ";": case ":": case ">": case " ": case "\n": case "\t":
                return [space];
            case "": case "!": case "-": case "/": case "(": case ")": case "[": case "]":
                return [];
            }
            return [atom(name === "|" ? "‖" : name)];
        },

        root: function () {
            this.skipBlanks();
            var degree = this.option();
            var inside = this.argument();
            var part = joined(inside);
            var text = part[1], markup = part[2];
            if (!bracketed(text) && (!oneThing(inside) || anyIn(text, COMPOUND))) {
                text = "(" + text + ")";
                markup = "(" + markup + ")";
            }
            var raised = script("sup", new MathParser(degree).sequence("end"));
            return [["root", raised[1] + "√" + text, raised[2] + "√" + markup]];
        },

        accent: function (mark, overAll) {
            var items = this.argument();
            if (!items.length) {
                return [];
            }
            function single(item) { return Array.from(item[1]).length === 1; }
            if (single(items[0]) && items.slice(1).every(isScript)) {
                return [atom((items[0][1] + mark).normalize("NFC"))].concat(items.slice(1));
            }
            if (overAll && items.every(function (item) { return isAtom(item) && single(item); })) {
                return [atom(items.map(function (item) { return item[1] + "\u0305"; }).join(""))];
            }
            return items;
        },

        table: function (name) {
            this.option();
            if (name in WITH_COLUMNS) {
                this.raw();
            }
            var rows = [];
            var row = [];
            for (;;) {
                row.push(this.sequence("cell"));
                if (this.char() === "&") {
                    this.at += 1;
                    continue;
                }
                rows.push(row);
                row = [];
                if (!this.char()) {
                    break;
                }
                if (this.command() === "end") {
                    this.raw();
                    break;
                }
                this.option();
            }
            var brackets = MATRICES[name];
            var between = name === "array" || name === "tabular" ? " | " : brackets || name === "cases" ? " " : "";
            var lines = [];
            rows.forEach(function (cells) {
                var line, empty;
                if (between) {
                    cells = cells.map(function (cell) { return joined(cell); });
                    line = ["atom", cells.map(function (cell) { return cell[1]; }).join(between),
                        cells.map(function (cell) { return cell[2]; }).join(between)];
                    empty = cells.every(function (cell) { return !trimSpaces(cell[1]); });
                } else {
                    line = joined([].concat.apply([], cells));
                    empty = !trimSpaces(line[1]);
                }
                if (!empty) {
                    lines.push(line);
                }
            });
            if (!lines.length) {
                return [];
            }
            var text = lines.map(function (line) { return line[1]; }).join(brackets ? "; " : "\n");
            var markup = lines.map(function (line) { return line[2]; }).join(brackets ? "; " : "<br>");
            if (brackets) {
                return [["atom", brackets.charAt(0) + text + brackets.charAt(1),
                    brackets.charAt(0) + markup + brackets.charAt(1)]];
            }
            if (lines.length === 1) {
                return [["atom", text, markup]];
            }
            return [["break", "\n", "<br>"], ["atom", text, markup], ["break", "\n", "<br>"]];
        },
    };

    // Anki's MathJax, and the older LaTeX in its three forms.
    var FORMULA = new RegExp("\\\\\\(([\\s\\S]*?)\\\\\\)|\\\\\\[([\\s\\S]*?)\\\\\\]|\\[\\$\\]([\\s\\S]*?)\\[/\\$\\]" +
        "|\\[\\$\\$\\]([\\s\\S]*?)\\[/\\$\\$\\]|\\[latex\\]([\\s\\S]*?)\\[/latex\\]", "g");
    var FORMULA_TEST = new RegExp(FORMULA.source);
    var AFTER_LABEL = /(?:^|[\s>;])[A-Z][.．、:：]$/;

    function formulasToHtml(value) {
        if (!FORMULA_TEST.test(value)) {
            return value;
        }
        return value.replace(FORMULA, function (whole, inline, display, short, shortDisplay, latex, at) {
            var source = [inline, display, short, shortDisplay, latex].filter(function (group) {
                return group !== undefined;
            })[0];
            source = decodeEntities(source.replace(/<\s*\/?\s*(?:br|div|p)\b[^>]*>/gi, " ").replace(/<[a-zA-Z/!][^>]*>/g, ""));
            var markup;
            try {
                markup = joined(new MathParser(source).sequence("end"))[2];
            } catch (error) {
                if (!(error instanceof RangeError)) {
                    throw error;
                }
                return whole;
            }
            markup = trimSpaces(markup);
            if (display !== undefined) {
                return " " + markup + " ";
            }
            return (AFTER_LABEL.test(value.slice(Math.max(0, at - 3), at)) ? " " : "") + markup;
        });
    }

    function attribute(tagSource, name) {
        var match = new RegExp("\\s" + name + "\\s*=\\s*(?:\"([^\"]*)\"|'([^']*)'|([^\\s>]+))", "i").exec(tagSource);
        if (!match) {
            return "";
        }
        return match[1] !== undefined ? match[1] : match[2] !== undefined ? match[2] : match[3];
    }

    function isColour(value) {
        value = value.trim().toLowerCase().replace(/\s*!important/g, "");
        var channels;
        if (/^#[0-9a-f]{3,4}$/.test(value)) {
            channels = [1, 2, 3].map(function (at) { return parseInt(value.charAt(at) + value.charAt(at), 16); });
        } else if (/^#(?:[0-9a-f]{6}|[0-9a-f]{8})$/.test(value)) {
            channels = [1, 3, 5].map(function (at) { return parseInt(value.slice(at, at + 2), 16); });
        } else if (value.indexOf("rgb") === 0) {
            channels = (value.match(/[0-9]+/g) || []).slice(0, 3).map(Number);
            if (channels.length < 3 ||
                    (/[,/]\s*0(?:\.0*)?%?\s*\)$/.test(value) && value.indexOf("rgba") === 0)) {
                return false;
            }
        } else {
            return /^[a-z]+$/.test(value) && !(value in PLAIN_COLOURS);
        }
        return Math.max.apply(null, channels) - Math.min.apply(null, channels) > COLOUR_SPREAD;
    }

    function standsOut(name, tagSource) {
        if (name in BOLD_TAGS) {
            return true;
        }
        if (name === "font" && isColour(attribute(tagSource, "color"))) {
            return true;
        }
        return attribute(tagSource, "style").split(";").some(function (rule) {
            var colon = rule.indexOf(":");
            var key = (colon < 0 ? rule : rule.slice(0, colon)).trim().toLowerCase();
            var value = colon < 0 ? "" : rule.slice(colon + 1).trim().toLowerCase();
            return (key === "font-weight" && /^(?:bold|[6-9]00)/.test(value)) ||
                ((key === "text-decoration" || key === "text-decoration-line") && value.indexOf("underline") >= 0) ||
                ((key === "color" || key === "background" || key === "background-color") && isColour(value));
        });
    }

    // Every side of a card is read twice, for its text and for its marks. On a
    // Kindle that is a third of the work, so the last few are remembered.
    var recent = new Map();

    function extractText(value) {
        var known = recent.get(value);
        if (!known) {
            known = readText(formulasToHtml(value));
            if (recent.size >= 8) {
                recent.clear();
            }
            recent.set(value, known);
        }
        return known;
    }

    // {parts, looks}: the text in pieces, and for each piece whether it stands
    // out and its raised/lowered run as [kind, number] or null.
    function readText(value) {
        var parts = [];
        var looks = [];
        var styles = [];
        // Open <sup>/<sub> as [kind, first part inside].
        var scripts = [];
        var scriptCount = 0;
        var index = 0;
        function add(text) {
            parts.push(text);
            looks.push([styles.some(function (style) { return style[1]; }), null]);
        }
        function closeScript(kind) {
            if (!scripts.length || scripts[scripts.length - 1][0] !== kind) {
                return;
            }
            var start = scripts.pop()[1];
            var content = parts.slice(start).join("").trim();
            var converted = scriptText(kind, content);
            if (converted[0] === content && converted[1] === null) {
                return;
            }
            var bold = looks.slice(start).some(function (look) { return look[0]; });
            parts.length = start;
            looks.length = start;
            scriptCount += 1;
            parts.push(converted[0]);
            looks.push([bold, converted[1] ? [converted[1], scriptCount] : null]);
        }
        function closeStyle(tag) {
            for (var i = styles.length - 1; i >= 0; i--) {
                if (styles[i][0] === tag) {
                    styles.length = i;
                    return;
                }
            }
        }
        // Open lists as [ordered, items so far], and cells in the current row.
        var lists = [];
        var cells = 0;
        // A table row stays on one line with " | " between cells; list items
        // get "• " or their number. Port of _TextExtractor._open/handle_endtag.
        function open(tag) {
            if (tag === "td" || tag === "th") {
                // The row (or the table) already started a line.
                add(cells ? " | " : "");
                cells += 1;
            } else if (tag === "tr") {
                cells = 0;
                add("\n");
            } else if (tag === "ul" || tag === "ol") {
                lists.push([tag === "ol", 0]);
                add("\n");
            } else if (tag === "li") {
                var marker = "• ";
                if (lists.length) {
                    lists[lists.length - 1][1] += 1;
                    if (lists[lists.length - 1][0]) {
                        marker = lists[lists.length - 1][1] + ". ";
                    }
                }
                add("\n" + marker);
            } else if (tag === "br" || BLOCK_TAGS[tag]) {
                add("\n");
            }
        }
        function close(tag) {
            if (tag === "sup" || tag === "sub") {
                closeScript(tag);
                return;
            }
            closeStyle(tag);
            if (tag === "td" || tag === "th" || tag === "tr" || tag === "li") {
                return;
            }
            if ((tag === "ul" || tag === "ol") && lists.length) {
                lists.pop();
            }
            if (BLOCK_TAGS[tag]) {
                add("\n");
            }
        }
        while (index < value.length) {
            var next = value.indexOf("<", index);
            if (next < 0) {
                add(decodeEntities(value.slice(index)));
                break;
            }
            if (next > index) {
                add(decodeEntities(value.slice(index, next)));
            }
            if (value.startsWith("<!--", next)) {
                var commentEnd = value.indexOf("-->", next + 4);
                index = commentEnd < 0 ? value.length : commentEnd + 3;
                continue;
            }
            if (value.startsWith("<!", next) || value.startsWith("<?", next)) {
                var declEnd = value.indexOf(">", next);
                index = declEnd < 0 ? value.length : declEnd + 1;
                continue;
            }
            var name = TAG_NAME.exec(value.slice(next, next + 40));
            if (!name) {
                add("<");
                index = next + 1;
                continue;
            }
            var tag = name[1].toLowerCase();
            var end = tagEnd(value, next);
            if (value.charAt(next + 1) === "/") {
                close(tag);
            } else {
                if (tag === "p" && !end[1]) {
                    closeStyle("p");
                }
                open(tag);
                if (!end[1]) {
                    if (tag === "sup" || tag === "sub") {
                        scripts.push([tag, parts.length]);
                    } else if (tag in STYLE_TAGS) {
                        styles.push([tag, standsOut(tag, value.slice(next, end[0]))]);
                    }
                }
            }
            index = end[0];
        }
        return { parts: parts, looks: looks };
    }

    var MAY_HAVE_MARKS = /<\s*(?:b|strong|u|ins|mark|font|sup|sub)\b|<[^>]*\sstyle\s*=/i;
    var MAX_MARKS = 200;

    // Where `text` stands out: [start, length, kind] in characters (code
    // points), kind "b", "sup" or "sub". Port of text_marks: the text and its
    // HTML sources differ in spaces only, or one is a part of the other.
    function textMarks(text, sources) {
        if (!sources.some(function (source) { return MAY_HAVE_MARKS.test(source) || FORMULA_TEST.test(source); })) {
            return [];
        }
        var solid = [];
        var target = [];
        Array.from(text).forEach(function (char, at) {
            if (!/\s/.test(char)) {
                solid.push(at);
                target.push(char);
            }
        });
        // Array positions, not UTF-16 ones: a rare character counts as one.
        function find(where, what, from) {
            for (var at = from; at + what.length <= where.length; at++) {
                var same = 0;
                while (same < what.length && where[at + same] === what[same]) {
                    same += 1;
                }
                if (same === what.length) {
                    return at;
                }
            }
            return -1;
        }
        var looks = solid.map(function () { return [false, null]; });
        var cursor = 0;
        sources.forEach(function (source, number) {
            var extracted = extractText(source);
            var chars = [];
            var found = [];
            extracted.parts.forEach(function (part, at) {
                var look = extracted.looks[at];
                Array.from(part).forEach(function (char) {
                    if (!/\s/.test(char)) {
                        chars.push(char);
                        found.push([look[0], look[1] && [look[1][0], number + "/" + look[1][1]]]);
                    }
                });
            });
            if (!chars.length || !target.length) {
                return;
            }
            var at = find(target, chars, cursor);
            if (at >= 0) {
                found.forEach(function (look, offset) { looks[at + offset] = look; });
                cursor = at + found.length;
            } else if (sources.length === 1) {
                at = find(chars, target, 0);
                if (at >= 0) {
                    looks = found.slice(at, at + solid.length);
                }
            }
        });
        // All of it in bold says nothing.
        if (looks.every(function (look) { return look[0]; })) {
            looks = looks.map(function (look) { return [false, look[1]]; });
        }

        var marks = [];
        function collect(kindOf) {
            var run = null;
            looks.forEach(function (look, at) {
                var key = kindOf(look);
                if (key && run && run.id === key[1]) {
                    run.last = solid[at];
                    return;
                }
                if (run) {
                    marks.push([run.first, run.last - run.first + 1, run.kind]);
                }
                run = key && { id: key[1], kind: key[0], first: solid[at], last: solid[at] };
            });
            if (run) {
                marks.push([run.first, run.last - run.first + 1, run.kind]);
            }
        }
        collect(function (look) { return look[0] ? ["b", "b"] : null; });
        collect(function (look) { return look[1]; });
        marks.sort(function (a, b) { return a[0] - b[0] || (a[2] < b[2] ? -1 : a[2] > b[2] ? 1 : 0); });
        return marks.slice(0, MAX_MARKS);
    }

    function htmlToText(value) {
        var text = extractText(value).parts.join("")
            .replace(/\r\n/g, "\n").replace(/\r/g, "\n");
        var lines = text.split("\n").map(function (line) {
            return line.split(/\s+/).filter(Boolean).join(" ");
        });
        var compact = [];
        for (var i = 0; i < lines.length; i++) {
            if (lines[i] || (compact.length && compact[compact.length - 1])) {
                compact.push(lines[i]);
            }
        }
        return compact.join("\n").trim();
    }

    var UNSUPPORTED_MARKUP = /<\s*(?:script|style|math|canvas)\b|\{\{\s*cloze\s*:|\{\{\s*c\d+\s*::/i;
    var MEDIA_MARKUP = /<\s*(?:img|audio|video|iframe|object|embed|svg)\b[^>]*>/gi;
    var MEDIA_SHORTCODE = /\[(?:sound|ankiimage):[^\]]*\]?/gi;
    // Non-global copies for .test(), whose g-flag siblings carry lastIndex.
    var MEDIA_MARKUP_TEST = /<\s*(?:img|audio|video|iframe|object|embed|svg)\b[^>]*>/i;
    var MEDIA_SHORTCODE_TEST = /\[(?:sound|ankiimage):[^\]]*\]?/i;
    var IMAGE_SRC = /<\s*img\b[^>]*\bsrc\s*=\s*(?:"([^"]+)"|'([^']+)'|([^\s>]+))/gi;
    var IMAGE_SHORTCODE = /\[ankiimage:([^\]]+)\]/gi;
    var IMAGE_SRC_TEST = /<\s*img\b[^>]*\bsrc\s*=\s*(?:"([^"]+)"|'([^']+)'|([^\s>]+))/i;
    var IMAGE_SHORTCODE_TEST = /\[ankiimage:([^\]]+)\]/i;
    var EMBEDDED_OPTION = /^\s*([A-Z])\s*[\.．、:：]\s*(.+?)\s*$/gm;
    // Answer labels at the start of the back ("A", "A、C", "B. ..."), but not
    // an English sentence that starts with "A" ("A good plan").
    var ANSWER_LABELS = /^\s*([A-Z](?:\s*[,，、/]\s*[A-Z])*)(?![^\S\n]+[a-z]{2,}(?:[\s,.;:!?'’-]|$))\s*[\.．、:：]?\s*(?:\s|$)/;
    // One cloze deletion with no nested "{{" or "}}" inside, so repeated
    // passes resolve nested clozes from the innermost out.
    var CLOZE = /\{\{c(\d+)::((?:(?!\{\{|\}\})[\s\S])*?)(?:::((?:(?!\{\{|\}\})[\s\S])*?))?\}\}/g;
    var IMAGE_OCCLUSION = "image-occlusion:";
    // Field names that usually hold the answer, for note types nothing else
    // recognised. Checked in this order.
    var BACK_HINTS = [
        "back", "answer", "背面", "后面", "答案", "response", "解析", "解释", "释义",
        "meaning", "definition", "translation", "翻译", "意思", "explanation",
    ];

    function cardText(value) {
        if (UNSUPPORTED_MARKUP.test(value)) {
            return [null, "unsupported_markup"];
        }
        return [htmlToText(value), null];
    }

    function withoutMedia(value) {
        return String(value == null ? "" : value).replace(MEDIA_MARKUP, " ").replace(MEDIA_SHORTCODE, " ");
    }

    function clean(value) {
        var result = cardText(withoutMedia(value));
        return result[1] ? null : result[0];
    }

    function charCount(value) {
        return Array.from(value).length;
    }

    // Note on the card where its text is bold, raised or lowered. Port of
    // _add_marks: `optionsFrom` is the options' own HTML, or the front's text
    // they were part of; only raised and lowered parts of an option count,
    // because bold could give the answer away.
    function addMarks(card, frontSources, backSources, optionsFrom) {
        [["front", frontSources], ["back", backSources]].forEach(function (side) {
            var marks = textMarks(card[side[0]], side[1].map(withoutMedia));
            if (marks.length) {
                card[side[0] + "_marks"] = marks;
            }
        });
        if (!optionsFrom || !optionsFrom.length || !card.options) {
            return;
        }
        var found;
        if (typeof optionsFrom === "string") {
            var whole = textMarks(optionsFrom, frontSources.map(withoutMedia));
            var cursor = card.front.length;
            found = card.options.map(function (option, index) {
                cursor = optionsFrom.indexOf(optionLabel(index), cursor) + 1;
                var at = optionsFrom.indexOf(option, cursor);
                cursor = Math.max(cursor, at + option.length);
                if (at < 0) {
                    return [];
                }
                var first = charCount(optionsFrom.slice(0, at));
                var end = first + charCount(option);
                return whole.filter(function (mark) {
                    return mark[0] >= first && mark[0] + mark[1] <= end;
                }).map(function (mark) { return [mark[0] - first, mark[1], mark[2]]; });
            });
        } else {
            found = card.options.map(function (option, index) {
                return textMarks(option, [withoutMedia(optionsFrom[index])]);
            });
        }
        found = found.map(function (marks) {
            return marks.filter(function (mark) { return mark[2] !== "b"; });
        });
        if (!found.some(function (marks) { return marks.length; })) {
            return;
        }
        card.options_marks = found;
        // The back repeats the right options.
        var backMarks = card.back_marks || [];
        card.correct_indices.forEach(function (index) {
            var label = optionLabel(index) + ". ";
            var at = card.back.indexOf(label + card.options[index]);
            if (at < 0) {
                return;
            }
            var first = charCount(card.back.slice(0, at)) + label.length;
            found[index].forEach(function (mark) {
                var known = backMarks.some(function (other) {
                    return other[0] === first + mark[0] && other[1] === mark[1] && other[2] === mark[2];
                });
                if (!known) {
                    backMarks.push([first + mark[0], mark[1], mark[2]]);
                }
            });
        });
        if (backMarks.length) {
            backMarks.sort(function (a, b) { return a[0] - b[0] || (a[2] < b[2] ? -1 : a[2] > b[2] ? 1 : 0); });
            card.back_marks = backMarks.slice(0, MAX_MARKS);
        }
    }

    function hasMedia(value) {
        return MEDIA_MARKUP_TEST.test(value) || MEDIA_SHORTCODE_TEST.test(value);
    }

    // ------------------------------------------------------------------
    // Name helpers
    // ------------------------------------------------------------------

    function nameKey(value) {
        return String(value).toLowerCase().replace(/[\s_-]+/g, "");
    }

    function optionOrder(value) {
        var normalized = nameKey(value);
        var numeric = /^(?:option|choice|select|选项)(\d+)$/.exec(normalized);
        if (numeric) {
            return parseInt(numeric[1], 10);
        }
        var letter = /^(?:option|choice|select|选项)([a-z])$/.exec(normalized);
        if (letter) {
            return letter[1].toUpperCase().charCodeAt(0) - 64;
        }
        if (/^[a-z]$/.test(normalized)) {
            return normalized.toUpperCase().charCodeAt(0) - 64;
        }
        return null;
    }

    function findIndex(indexes, names) {
        for (var i = 0; i < names.length; i++) {
            var key = nameKey(names[i]);
            if (key in indexes) {
                return indexes[key];
            }
        }
        return null;
    }

    function parseMappingIndexes(value, fieldCount, label) {
        if (value == null) {
            return [];
        }
        if (!Array.isArray(value)) {
            throw AnkiError(label + " must be a list of field indexes");
        }
        var indexes = [];
        for (var i = 0; i < value.length; i++) {
            var index = typeof value[i] === "number" ? Math.trunc(value[i])
                : /^-?\d+$/.test(String(value[i]).trim()) ? parseInt(value[i], 10)
                : NaN;
            if (!isFinite(index)) {
                throw AnkiError(label + " contains a non-integer field index");
            }
            if (index < 0 || index >= fieldCount) {
                throw AnkiError(label + " field index " + index + " is out of range");
            }
            indexes.push(index);
        }
        return indexes;
    }

    function extractField(fields, index) {
        return index >= 0 && index < fields.length ? fields[index] : "";
    }

    function field(fields, index) {
        return extractField(fields, index == null ? -1 : index);
    }

    function joinedText(fields, indexes) {
        var parts = [];
        for (var i = 0; i < indexes.length; i++) {
            var part = clean(field(fields, indexes[i]));
            if (part) {
                parts.push(part);
            }
        }
        return parts.join("\n");
    }

    function fieldsAt(fields, indexes) {
        return indexes.map(function (index) { return field(fields, index); });
    }

    // Back field for an unrecognised note type: a field named like an
    // answer, else the first later field with text or an image in the first
    // note.
    function suggestBack(names, sample) {
        if (names.length < 2) {
            return [];
        }
        var keyed = Object.create(null);
        for (var i = 1; i < names.length; i++) {
            keyed[nameKey(names[i])] = i;
        }
        for (var h = 0; h < BACK_HINTS.length; h++) {
            var key = nameKey(BACK_HINTS[h]);
            if (key in keyed) {
                return [keyed[key]];
            }
        }
        for (var index = 1; index < names.length; index++) {
            var value = extractField(sample, index);
            if (clean(value) || IMAGE_SRC_TEST.test(value) || IMAGE_SHORTCODE_TEST.test(value)) {
                return [index];
            }
        }
        return [names.length - 1];
    }

    // Per template ord: the fields its question side shows, and the field its
    // {{type:Field}} box checks. Port of _template_refs.
    function templateRefs(model, indexes) {
        var result = {};
        var templates = Array.isArray(model.tmpls) ? model.tmpls : [];
        templates.forEach(function (template, position) {
            if (template === null || typeof template !== "object" || Array.isArray(template)) {
                return;
            }
            var templateOrd = Number.isInteger(template.ord) ? template.ord : position;
            var shown = [];
            var typed = null;
            var pattern = /\{\{([^{}]+)\}\}/g;
            var qfmt = String(template.qfmt || "");
            var match;
            while ((match = pattern.exec(qfmt)) !== null) {
                var ref = match[1].trim();
                if (!ref || "#^/!".indexOf(ref.charAt(0)) >= 0) {
                    continue;
                }
                var parts = ref.split(":").map(function (part) { return part.trim(); });
                var key = nameKey(parts[parts.length - 1]);
                if (!(key in indexes)) {
                    continue;
                }
                if (shown.indexOf(indexes[key]) < 0) {
                    shown.push(indexes[key]);
                }
                var lowered = parts.map(function (part) { return part.toLowerCase(); });
                if (lowered[0] === "type" && lowered.indexOf("cloze") < 0) {
                    typed = indexes[key];
                }
            }
            result[templateOrd] = { shown: shown, typed: typed };
        });
        return result;
    }

    function isClozeModel(model) {
        return typeof model.type === "number" && model.type === 1;
    }

    // Fields the cloze template reads ({{cloze:Text}}), in field order.
    function clozeFieldIndexes(model, indexes) {
        var found = {};
        var templates = Array.isArray(model.tmpls) ? model.tmpls : [];
        templates.forEach(function (template) {
            if (template === null || typeof template !== "object" || Array.isArray(template)) {
                return;
            }
            var pattern = /\{\{cloze:([^}]+)\}\}/gi;
            var qfmt = String(template.qfmt || "");
            var match;
            while ((match = pattern.exec(qfmt)) !== null) {
                var key = nameKey(match[1].split(":").pop());
                if (key in indexes) {
                    found[indexes[key]] = true;
                }
            }
        });
        var result = Object.keys(found).map(Number).sort(function (a, b) { return a - b; });
        if (result.length) {
            return result;
        }
        var textIndex = findIndex(indexes, ["text", "文字", "正文"]);
        if (textIndex !== null) {
            return [textIndex];
        }
        return Object.keys(indexes).length ? [0] : [];
    }

    // Render cloze `number` hidden (front) or revealed (back). Other cloze
    // numbers show their text. Returns [html, raw answers of the active cloze].
    function renderCloze(value, number, reveal) {
        var answers = [];
        function replace(whole, clozeNumber, answer, hint) {
            if (parseInt(clozeNumber, 10) !== number) {
                return answer;
            }
            answers.push(answer);
            // Bold, as Anki shows it.
            return "<b>[" + (reveal ? answer : hint || "...") + "]</b>";
        }
        var previous = null;
        while (previous !== value) {
            previous = value;
            value = value.replace(CLOZE, replace);
        }
        return [value, answers];
    }

    // Raw/clean front and back for one cloze card, or a skip reason string.
    function clozeCard(fields, model, number) {
        var rawFrontParts = [];
        var rawBackParts = [];
        var answers = [];
        model.frontIndexes.forEach(function (index) {
            var hidden = renderCloze(field(fields, index), number, false);
            var revealed = renderCloze(field(fields, index), number, true);
            rawFrontParts.push(hidden[0]);
            rawBackParts.push(revealed[0]);
            answers = answers.concat(hidden[1]);
        });
        if (!answers.length) {
            return "cloze_not_found";
        }
        if (answers.some(function (answer) {
            return decodeEntities(answer).trim().indexOf(IMAGE_OCCLUSION) === 0;
        })) {
            return "image_occlusion";
        }
        var front = rawFrontParts.map(clean).filter(Boolean).join("\n");
        var backParts = rawBackParts.map(clean).filter(Boolean);
        var extra = joinedText(fields, model.backIndexes);
        if (extra) {
            backParts.push(extra);
        }
        var expected = [];
        answers.forEach(function (answer) {
            var text = clean(answer);
            if (text && expected.indexOf(text) < 0) {
                expected.push(text);
            }
        });
        return {
            frontSources: rawFrontParts,
            backSources: rawBackParts.concat(fieldsAt(fields, model.backIndexes)),
            front: front,
            back: backParts.join("\n"),
            expected: expected,
        };
    }

    function parseTags(rawTags) {
        return String(rawTags == null ? "" : rawTags).split(/\s+/).filter(Boolean);
    }

    function deckName(decks, deckId) {
        var raw = decks[String(deckId)];
        if (!raw) {
            return null;
        }
        var name = raw.name;
        return name ? String(name) : null;
    }

    // ------------------------------------------------------------------
    // Note-type detection (port of _models)
    // ------------------------------------------------------------------

    function detectModels(rawModels, fieldMapping) {
        if (!rawModels || rawModels.trim() === "" || rawModels.trim() === "{}") {
            throw AnkiError("collection has no note types");
        }
        var raw;
        try {
            raw = JSON.parse(rawModels);
        } catch (error) {
            throw AnkiError("collection models JSON is invalid: " + error.message);
        }
        if (raw === null || typeof raw !== "object" || Array.isArray(raw)) {
            throw AnkiError("collection models are not a note-type table");
        }

        var mapping = fieldMapping || {};
        var supported = {};
        var unsupported = [];
        var modelIds = Object.keys(raw);
        for (var m = 0; m < modelIds.length; m++) {
            var model = raw[modelIds[m]];
            if (model === null || typeof model !== "object" || Array.isArray(model)) {
                unsupported.push("Unnamed: malformed_note_type");
                continue;
            }
            var name = String(model.name == null ? "Unnamed" : model.name);
            var modelId;
            try {
                modelId = strictInt(model.id);
            } catch (idError) {
                unsupported.push(name + ": malformed_id");
                continue;
            }
            var fields = model.flds || [];
            if (!Array.isArray(fields)) {
                unsupported.push(name + ": malformed_fields");
                continue;
            }
            var indexes = Object.create(null);
            var names = [];
            for (var f = 0; f < fields.length; f++) {
                var entry = fields[f];
                if (entry === null || typeof entry !== "object" || Array.isArray(entry)) {
                    continue;
                }
                var fieldName = String(entry.name == null ? "" : entry.name);
                indexes[nameKey(fieldName)] = f;
                names.push(fieldName);
            }
            var optionPairs = [];
            for (var n = 0; n < names.length; n++) {
                var order = optionOrder(names[n]);
                if (order !== null) {
                    optionPairs.push([order, n]);
                }
            }
            optionPairs.sort(function (a, b) { return a[0] - b[0]; });
            var optionIndexes = optionPairs.map(function (pair) { return pair[1]; });
            var questionIndex = findIndex(indexes, ["question", "front", "prompt", "题目", "问题"]);
            var correctIndex = findIndex(indexes,
                ["correct", "correct answer", "answer", "答案", "正确选项", "正确答案"]);
            var explanationIndex = findIndex(indexes,
                ["explanation", "解析", "notes", "back", "说明", "answer explanation"]);
            var packedOptionsIndex = findIndex(indexes,
                ["options", "选项", "choices", "optionlist"]);
            var nameHint = name.toLowerCase();
            var forcedMultiple = ["multiple", "multi", "多选"].some(function (token) {
                return nameHint.indexOf(token) >= 0;
            });
            var detected = null;
            var reason = null;
            if (isClozeModel(model)) {
                var clozeIndexes = clozeFieldIndexes(model, indexes);
                var extraIndex = findIndex(indexes, ["back extra", "extra", "背面额外"]);
                detected = {
                    modelId: modelId, name: name, kind: "cloze",
                    optionIndexes: [], packedOptionsIndex: null,
                    correctIndex: null, explanationIndex: null,
                    forcedMultiple: false,
                    frontIndexes: clozeIndexes,
                    backIndexes: extraIndex !== null && clozeIndexes.indexOf(extraIndex) < 0
                        ? [extraIndex] : [],
                };
            } else if (optionIndexes.length > 64) {
                reason = name + ": too_many_options";
            } else if (optionIndexes.length >= 2 && questionIndex !== null && correctIndex !== null) {
                detected = {
                    modelId: modelId, name: name, kind: "choice",
                    questionIndex: questionIndex, optionIndexes: optionIndexes,
                    packedOptionsIndex: null, correctIndex: correctIndex,
                    explanationIndex: explanationIndex, forcedMultiple: forcedMultiple,
                    frontIndexes: [questionIndex],
                    backIndexes: explanationIndex !== null ? [explanationIndex] : [],
                };
            } else if (packedOptionsIndex !== null && questionIndex !== null && correctIndex !== null) {
                detected = {
                    modelId: modelId, name: name, kind: "choice",
                    questionIndex: questionIndex, optionIndexes: [],
                    packedOptionsIndex: packedOptionsIndex, correctIndex: correctIndex,
                    explanationIndex: explanationIndex, forcedMultiple: forcedMultiple,
                    frontIndexes: [questionIndex],
                    backIndexes: explanationIndex !== null ? [explanationIndex] : [],
                };
            } else {
                var frontIndex = findIndex(indexes,
                    ["front", "question", "prompt", "正面", "前面", "题目", "问题"]);
                var backIndex = findIndex(indexes,
                    ["back", "answer", "背面", "后面", "答案", "response", "解析"]);
                if (frontIndex !== null && backIndex !== null) {
                    detected = {
                        modelId: modelId, name: name, kind: "short_answer",
                        frontIndex: frontIndex, backIndex: backIndex,
                        optionIndexes: [], packedOptionsIndex: null,
                        correctIndex: null, explanationIndex: null,
                        forcedMultiple: false,
                        frontIndexes: [frontIndex], backIndexes: [backIndex],
                    };
                } else {
                    reason = name + ": no_supported_card_shape";
                }
            }

            var spec = mapping[String(modelId)];
            if (spec !== null && spec !== undefined && typeof spec === "object" && !Array.isArray(spec)) {
                var mappedFront = parseMappingIndexes(spec.front, names.length, name + " front");
                var mappedBack = parseMappingIndexes(spec.back, names.length, name + " back");
                if (mappedFront.length) {
                    if (detected && detected.kind === "cloze") {
                        detected = {
                            modelId: modelId, name: name, kind: "cloze",
                            optionIndexes: [], packedOptionsIndex: null,
                            correctIndex: null, explanationIndex: null,
                            forcedMultiple: false,
                            frontIndexes: mappedFront, backIndexes: mappedBack,
                        };
                    } else if (detected && detected.kind === "choice") {
                        detected = {
                            modelId: modelId, name: name, kind: "choice",
                            questionIndex: mappedFront[0],
                            optionIndexes: detected.optionIndexes,
                            packedOptionsIndex: detected.packedOptionsIndex,
                            correctIndex: detected.correctIndex,
                            explanationIndex: mappedBack.length ? mappedBack[0] : detected.explanationIndex,
                            forcedMultiple: detected.forcedMultiple,
                            frontIndexes: mappedFront, backIndexes: mappedBack,
                        };
                    } else {
                        detected = {
                            modelId: modelId, name: name, kind: "short_answer",
                            frontIndex: mappedFront[0],
                            backIndex: mappedBack.length ? mappedBack[0] : null,
                            optionIndexes: [], packedOptionsIndex: null,
                            correctIndex: null, explanationIndex: null,
                            forcedMultiple: false,
                            frontIndexes: mappedFront, backIndexes: mappedBack,
                        };
                    }
                }
            }
            if (detected && detected.kind === "short_answer") {
                var refs = templateRefs(model, indexes);
                var frontSet = detected.frontIndexes;
                var backSet = detected.backIndexes;
                detected.reverseOrds = Object.keys(refs).map(Number).filter(function (templateOrd) {
                    var shownFields = refs[templateOrd].shown;
                    return templateOrd !== 0
                        && shownFields.some(function (index) { return backSet.indexOf(index) >= 0; })
                        && !shownFields.some(function (index) { return frontSet.indexOf(index) >= 0; });
                }).sort(function (a, b) { return a - b; });
                detected.typeAnswerIndex = refs[0] ? refs[0].typed : null;
            }
            if (detected) {
                supported[modelId] = detected;
            } else if (reason) {
                unsupported.push(reason);
            }
        }
        return [supported, unsupported];
    }

    function strictInt(value) {
        if (typeof value === "boolean") {
            return value ? 1 : 0;
        }
        if (typeof value === "number" && isFinite(value)) {
            return Math.trunc(value);
        }
        if (typeof value === "string" && /^[-+]?\d+$/.test(value.trim())) {
            return parseInt(value, 10);
        }
        throw new TypeError("not an integer");
    }

    // ------------------------------------------------------------------
    // Media
    // ------------------------------------------------------------------

    function safeMediaName(value) {
        var name = String(value).split("/").pop().split("\\").pop();
        name = name.replace(/[^A-Za-z0-9._-]+/g, "_");
        return name || "image";
    }

    function splitName(name) {
        var dot = name.lastIndexOf(".");
        if (dot <= 0) {
            return { stem: name, suffix: "" };
        }
        return { stem: name.slice(0, dot), suffix: name.slice(dot) };
    }

    function sniffDimensions(data) {
        return K.imageDimensions(data) || { width: 600, height: 400 };
    }

    function ApkgArchive(fileBytes, fileName) {
        if (String(fileName || "").slice(-5).toLowerCase() !== ".apkg") {
            throw AnkiError("the Kindle importer accepts an .apkg file");
        }
        this.fileName = fileName;
        this._mediaCatalog = null;
        try {
            this.zip = new K.ZipReader(fileBytes);
        } catch (error) {
            throw AnkiError("cannot open " + fileName + ": " + error.message);
        }
    }

    // Anki's default export: everything zstd-compressed, the cards in
    // collection.anki21b, and collection.anki2 only a placeholder note asking
    // to update Anki. With "Support older Anki versions" none of this applies.
    ApkgArchive.prototype.isCompressedExport = function () {
        return this.zip.has("collection.anki21b") && !this.zip.has("collection.anki21");
    };

    // Read the collection, the media list or a media file, uncompressed.
    ApkgArchive.prototype.readFile = function (name) {
        var compressed = this.isCompressedExport();
        return this.zip.read(name).then(function (bytes) {
            if (!compressed) {
                return bytes;
            }
            try {
                return K.unzstd(bytes, K.MAX_ZIP_ENTRY_BYTES);
            } catch (error) {
                throw AnkiError("cannot decompress " + name + ": " + error.message);
            }
        });
    };

    ApkgArchive.prototype.collectionName = function () {
        if (this.isCompressedExport()) {
            return "collection.anki21b";
        }
        if (this.zip.has("collection.anki21")) {
            return "collection.anki21";
        }
        if (this.zip.has("collection.anki2")) {
            return "collection.anki2";
        }
        throw AnkiError(".apkg has no collection.anki21 or collection.anki2");
    };

    ApkgArchive.prototype.readCollection = function () {
        return this.readFile(this.collectionName()).then(function (bytes) {
            try {
                return new K.SQLite(bytes);
            } catch (error) {
                throw AnkiError("cannot read Anki collection tables: " + error.message);
            }
        });
    };

    // [number, value] of each field in a protobuf message: a number for a
    // varint, bytes for text and nested messages.
    function messageFields(data) {
        var offset = 0;
        var fields = [];
        function varint() {
            var value = 0;
            for (var scale = 1, count = 0; count < 10; scale *= 128, count++) {
                if (offset >= data.length) break;
                var byte = data[offset++];
                value += (byte & 0x7F) * scale;
                if (byte < 0x80) return value;
            }
            throw AnkiError("damaged message in the Anki export");
        }
        while (offset < data.length) {
            var tag = varint();
            var kind = tag % 8;
            var number = Math.floor(tag / 8);
            if (kind === 0) {
                fields.push([number, varint()]);
                continue;
            }
            var size = kind === 2 ? varint() : kind === 1 ? 8 : kind === 5 ? 4 : Infinity;
            if (offset + size > data.length) {
                throw AnkiError("damaged message in the Anki export");
            }
            fields.push([number, data.subarray(offset, offset + size)]);
            offset += size;
        }
        return fields;
    }

    function messageNumber(data, number, fallback) {
        return messageFields(data).reduce(function (found, field) {
            return field[0] === number && typeof field[1] === "number" ? field[1] : found;
        }, fallback);
    }

    function messageText(data, number) {
        return messageFields(data).reduce(function (found, field) {
            return field[0] === number && typeof field[1] !== "number"
                ? new TextDecoder("utf-8").decode(field[1]) : found;
        }, "");
    }

    ApkgArchive.prototype.mediaCatalog = function () {
        if (this._mediaCatalog) {
            return this._mediaCatalog;
        }
        var compressed = this.isCompressedExport();
        this._mediaCatalog = this.readFile("media").then(function (bytes) {
            if (compressed) {
                return messageFields(bytes).filter(function (field) {
                    return field[0] === 1 && typeof field[1] !== "number";
                }).map(function (field, index) {
                    return [String(messageNumber(field[1], 255, index)), messageText(field[1], 1)];
                });
            }
            var raw = JSON.parse(new TextDecoder("utf-8").decode(bytes));
            if (raw === null || typeof raw !== "object" || Array.isArray(raw)) {
                return [];
            }
            return Object.keys(raw).map(function (archiveName) {
                return [archiveName, String(raw[archiveName])];
            });
        }).catch(function () {
            return [];
        }).then(function (entries) {
            return entries.map(function (entry) {
                return [entry[0], decodeEntities(entry[1])];
            });
        });
        // Filter to entries that really exist in the archive, then allocate
        // unique output names against the full set up front so a deduplicated
        // name can never collide with a later real name.
        var self = this;
        return this._mediaCatalog.then(function (entries) {
            var present = [];
            var taken = {};
            entries.forEach(function (entry) {
                if (self.zip.has(entry[0])) {
                    present.push(entry);
                }
            });
            var finalNames = present.map(function (entry) {
                var base = safeMediaName(entry[1]);
                var candidate = base;
                var counter = 1;
                while (candidate in taken) {
                    counter += 1;
                    var parts = splitName(base);
                    candidate = parts.stem + "_" + counter + parts.suffix;
                }
                taken[candidate] = true;
                return candidate;
            });
            // Sizes stay unknown here: decompressing every file (audio too)
            // at once runs a phone's browser out of memory on large decks.
            // fillImageSizes reads only the images cards use, one at a time.
            var catalog = {};
            for (var i = 0; i < present.length; i++) {
                catalog[present[i][1]] = {
                    archiveName: present[i][0],
                    name: finalNames[i],
                    width: null,
                    height: null,
                };
            }
            return catalog;
        });
    };

    // Set width/height on every image reference in cards, reading each
    // referenced file once and in turn so only one is in memory at a time.
    function fillImageSizes(archive, catalog, cards) {
        var refsByName = {};
        cards.forEach(function (card) {
            ["front_images", "back_images"].forEach(function (field) {
                (card[field] || []).forEach(function (ref) {
                    (refsByName[ref.name] = refsByName[ref.name] || []).push(ref);
                });
            });
        });
        var archiveNames = {};
        Object.keys(catalog).forEach(function (sourceName) {
            archiveNames[catalog[sourceName].name] = catalog[sourceName].archiveName;
        });
        return Object.keys(refsByName).sort().reduce(function (previous, name) {
            return previous.then(function () {
                return archive.readFile(archiveNames[name]).then(sniffDimensions, function () {
                    return sniffDimensions(new Uint8Array(0));
                }).then(function (dimensions) {
                    refsByName[name].forEach(function (ref) {
                        ref.width = dimensions.width;
                        ref.height = dimensions.height;
                    });
                });
            });
        }, Promise.resolve());
    }

    function catalogAsset(catalog, sourceName) {
        var base = sourceName.split("/").pop().split("\\").pop();
        return catalog[sourceName] || catalog[base];
    }

    function imageSources(value) {
        var names = [];
        var match;
        IMAGE_SRC.lastIndex = 0;
        while ((match = IMAGE_SRC.exec(value)) !== null) {
            names.push(match[1] != null ? match[1] : match[2] != null ? match[2] : match[3]);
        }
        IMAGE_SHORTCODE.lastIndex = 0;
        while ((match = IMAGE_SHORTCODE.exec(value)) !== null) {
            names.push(match[1]);
        }
        return names;
    }

    function imageRefs(value, catalog) {
        var names = imageSources(value);
        var result = [];
        var seen = {};
        for (var i = 0; i < names.length; i++) {
            var sourceName = decodeEntities(names[i]).trim();
            var asset = catalogAsset(catalog, sourceName);
            if (!asset) {
                // Anki's editor stores names with spaces or CJK URL-encoded.
                try {
                    asset = catalogAsset(catalog, decodeURIComponent(sourceName));
                } catch (malformed) {
                    asset = null;
                }
            }
            if (!asset || asset.name in seen) {
                continue;
            }
            seen[asset.name] = true;
            result.push({ name: asset.name, width: asset.width, height: asset.height });
        }
        // A pack allows this many images per side; more would fail the whole pack.
        return result.slice(0, MAX_IMAGES_PER_CARD);
    }

    // ------------------------------------------------------------------
    // Choice answers
    // ------------------------------------------------------------------

    function optionLabel(index) {
        var label = "";
        index += 1;
        while (index > 0) {
            var remainder = (index - 1) % 26;
            label = String.fromCharCode(65 + remainder) + label;
            index = Math.floor((index - 1) / 26);
        }
        return label;
    }

    var POSITIONS = /^[0-9]+(?:[\s|,，;；\/、]+[0-9]+)*$/;

    // Which of `options` the answer field names. Null is an option field left
    // blank: it keeps its place, but nothing refers to it. `packed`: the
    // options come from one || field, where numbers are positions.
    // Port of _correct_indices.
    function correctIndices(raw, options, packed) {
        var value = String(raw == null ? "" : raw).replace(/<[^>]+>/g, " ").trim();
        var upper = value.toUpperCase();
        function offered(index) {
            return index >= 0 && index < options.length && options[index] !== null;
        }
        if (packed && POSITIONS.test(value)) {
            // Before the texts: of 2||4||6||8, answer 2 is the second one, 4.
            var positions = sortedUnique(value.match(/[0-9]+/g).map(function (number) {
                return parseInt(number, 10) - 1;
            }));
            if (positions.every(offered)) {
                return positions;
            }
        }

        var optionByText = {};
        for (var o = 0; o < options.length; o++) {
            if (options[o]) {
                optionByText[options[o].replace(/\s+/g, "").toLowerCase()] = o;
            }
        }
        var tokens = value.split(/[,，;；/、\s]+/).filter(Boolean);
        var tokenMatches = [];
        for (var t = 0; t < tokens.length; t++) {
            var key = tokens[t].replace(/\s+/g, "").toLowerCase();
            if (key in optionByText) {
                tokenMatches.push(optionByText[key]);
            }
        }
        if (tokenMatches.length && tokenMatches.length === tokens.length) {
            return sortedUnique(tokenMatches);
        }
        var normalized = value.replace(/\s+/g, "").toLowerCase();
        for (var n = 0; n < options.length; n++) {
            if (options[n] && normalized === options[n].replace(/\s+/g, "").toLowerCase()) {
                return [n];
            }
        }

        // Run-together labels ("ACD") only when short and every letter is an
        // option, so a word such as "MITOCHONDRIA" is not read as labels.
        var condensed = upper.replace(/ /g, "");
        var runTogether = /^[A-Z]+$/.test(condensed) && condensed.length <= options.length &&
            condensed.split("").every(function (letter) {
                return offered(letter.charCodeAt(0) - 65);
            });
        var found = [];
        for (var i = 0; i < options.length; i++) {
            var letter = String.fromCharCode(65 + i);
            var bounded = new RegExp("(?:^|[^A-Z])" + letter + "(?:$|[^A-Z])").test(upper);
            if (offered(i) && (bounded || (runTogether && condensed.indexOf(letter) >= 0))) {
                found.push(i);
            }
        }
        if (found.length) {
            return sortedUnique(found);
        }

        var numbers = value.match(/\d+/g);
        if (numbers && numbers.length &&
            numbers.every(function (number) {
                return offered(parseInt(number, 10) - 1);
            })) {
            return sortedUnique(numbers.map(function (number) { return parseInt(number, 10) - 1; }));
        }
        return [];
    }

    function sortedUnique(values) {
        return Array.from(new Set(values)).sort(function (a, b) { return a - b; });
    }

    // The options with their places: an empty one counts as well.
    function packedOptionParts(raw) {
        var text = String(raw == null ? "" : raw).replace(/<br\s*\/?>/gi, "\n");
        return text.split(/\|\|/).map(function (part) { return part.trim(); });
    }

    function packedOptions(raw) {
        var parts = packedOptionParts(raw);
        var options = [];
        for (var i = 0; i < parts.length; i++) {
            var item = clean(parts[i]);
            if (item) {
                options.push(item);
            }
        }
        return options;
    }

    var MISSING_IMAGE = "（图片缺失）";

    // The text of each option: null for a blank field, "" when there is
    // nothing a Kindle can show. An option's images join the question's
    // images and the option says which ones ("（见图）（图2）").
    // Port of _options_with_images.
    function optionsWithImages(rawOptions, frontImages, catalog) {
        return rawOptions.map(function (raw) {
            var text = clean(raw) || "";
            var numbers = [];
            imageRefs(raw, catalog).forEach(function (image) {
                var names = frontImages.map(function (item) { return item.name; });
                if (names.indexOf(image.name) < 0) {
                    if (frontImages.length >= MAX_IMAGES_PER_CARD) {
                        return;
                    }
                    frontImages.push(image);
                    names.push(image.name);
                }
                numbers.push(String(names.indexOf(image.name) + 1));
            });
            if (numbers.length) {
                text = (text ? text + " " : "") + "（图" + numbers.join("、") + "）";
            } else if (!text && imageSources(raw).length) {
                text = MISSING_IMAGE;
            }
            return text || (hasMedia(raw) ? "" : null);
        });
    }

    var OPTION_LINE_START = /^\s*([A-Z])\s*[\.．、:：]/;

    // Put options written on one line ("A. 30% B. 20% C. 40%") on lines of
    // their own. Only the next letter in order splits a line, and only after
    // a space and not before a letter, so "采用 B.O.T 模式" stays whole.
    // Port of _split_inline_options.
    function splitInlineOptions(text) {
        var lines = [];
        var expected = null;
        text.split("\n").forEach(function (line) {
            var start = OPTION_LINE_START.exec(line);
            if (!start || (start[1] !== "A" && start[1] !== expected)) {
                lines.push(line);
                expected = null;
                return;
            }
            var label = start[1];
            while (label < "Z") {
                var following = String.fromCharCode(label.charCodeAt(0) + 1);
                var split = new RegExp("\\s" + following + "\\s*[\\.．、:：](?![A-Za-z.])")
                    .exec(line.slice(start[0].length));
                if (!split) {
                    break;
                }
                var cut = start[0].length + split.index;
                lines.push(line.slice(0, cut));
                line = line.slice(cut).replace(/^\s+/, "");
                start = OPTION_LINE_START.exec(line);
                label = following;
            }
            lines.push(line);
            expected = String.fromCharCode(label.charCodeAt(0) + 1);
        });
        return lines.join("\n");
    }

    function embeddedChoice(front, back) {
        front = splitInlineOptions(front);
        var matches = [];
        var match;
        EMBEDDED_OPTION.lastIndex = 0;
        while ((match = EMBEDDED_OPTION.exec(front)) !== null) {
            matches.push(match);
        }
        if (matches.length < 2 || matches[0][1] !== "A") {
            return null;
        }
        var labels = matches.map(function (item) { return item[1]; });
        for (var i = 0; i < labels.length; i++) {
            if (labels[i] !== String.fromCharCode(65 + i)) {
                return null;
            }
        }
        var question = front.slice(0, matches[0].index).trim();
        var options = matches.map(function (item) { return item[2].trim(); });
        if (!question || options.some(function (option) { return !option; })) {
            return null;
        }
        var answerMatch = ANSWER_LABELS.exec(back);
        if (!answerMatch) {
            return null;
        }
        var answerLabels = (answerMatch[1].toUpperCase().match(/[A-Z]/g)) || [];
        var correct = answerLabels.map(function (label) { return label.charCodeAt(0) - 65; });
        if (!correct.length || correct.some(function (index) { return index >= options.length; })) {
            return null;
        }
        return [question, options, sortedUnique(correct)];
    }

    // ------------------------------------------------------------------
    // Collection reading
    // ------------------------------------------------------------------

    function collectRows(database) {
        var cards = database.table("cards");
        if (!cards) {
            throw AnkiError("cannot read Anki collection tables: missing cards table");
        }
        var notes = database.table("notes");
        var noteById = {};
        if (notes) {
            notes.rows.forEach(function (note) {
                noteById[note.id] = note;
            });
        }
        var hasOdid = cards.columns.indexOf("odid") >= 0;
        var rows = cards.rows.map(function (card) {
            var note = card.nid != null ? noteById[card.nid] : null;
            return {
                cardId: card.id,
                noteId: note ? note.id : null,
                deckId: card.did,
                originalDeckId: hasOdid ? card.odid : null,
                cardOrd: card.ord,
                modelId: note ? note.mid : null,
                tags: note ? note.tags : null,
                fields: note ? note.flds : null,
            };
        });
        rows.sort(function (a, b) {
            return (a.deckId == null ? -1 : a.deckId) - (b.deckId == null ? -1 : b.deckId)
                || a.cardId - b.cardId;
        });
        return rows;
    }

    // ------------------------------------------------------------------
    // inspect / import
    // ------------------------------------------------------------------

    // The note types and decks as the JSON that older collections keep in
    // col. Newer collections have tables for them; only what the converter
    // uses is translated.
    function readNewTables(database) {
        var models = {};
        function byOrd(name) {
            var table = database.table(name);
            return table ? table.rows.sort(function (a, b) { return a.ord - b.ord; }) : [];
        }
        database.table("notetypes").rows.forEach(function (row) {
            models[row.id] = {
                id: row.id, name: row.name, type: messageNumber(row.config, 1, 0), flds: [], tmpls: [],
            };
        });
        byOrd("fields").forEach(function (row) {
            if (models[row.ntid]) models[row.ntid].flds.push({ name: row.name });
        });
        byOrd("templates").forEach(function (row) {
            if (models[row.ntid]) {
                models[row.ntid].tmpls.push({ ord: row.ord, qfmt: messageText(row.config, 1) });
            }
        });
        var decks = {};
        var deckTable = database.table("decks");
        (deckTable ? deckTable.rows : []).forEach(function (row) {
            decks[row.id] = { id: row.id, name: String(row.name).replace(/\x1f/g, "::") };
        });
        return { modelsText: JSON.stringify(models), decks: decks, decksError: false };
    }

    function readCollectionJson(database) {
        if (database.master().notetypes) {
            return readNewTables(database);
        }
        var col = database.table("col");
        if (!col) {
            throw AnkiError("collection database is missing the col table: missing col table");
        }
        var row = col.rows[0];
        if (!row) {
            throw AnkiError("collection database has no col row");
        }
        var models;
        try {
            models = JSON.parse(row.models);
        } catch (error) {
            models = undefined;
        }
        var decks;
        try {
            decks = JSON.parse(row.decks);
        } catch (error) {
            decks = undefined;
        }
        return { modelsText: row.models, decks: decks, decksError: decks === undefined };
    }

    function ApkgInspector(archive) {
        this.archive = archive;
    }

    ApkgInspector.prototype.read = function () {
        var self = this;
        return this.archive.readCollection().then(function (database) {
            var collection = readCollectionJson(database);
            var detected = detectModels(collection.modelsText, null);
            var supported = detected[0];
            var unsupported = detected[1];
            // inspect is deliberately lenient about a broken decks table;
            // importApkg is the one that refuses to continue on it.
            var decks = collection.decksError || collection.decks === null ||
                typeof collection.decks !== "object" || Array.isArray(collection.decks)
                ? {}
                : collection.decks;
            var samples = {};
            var notes = database.table("notes");
            if (notes) {
                notes.rows.forEach(function (note) {
                    if (note.mid == null) {
                        return;
                    }
                    if (!(note.mid in samples)) {
                        samples[note.mid] = String(note.flds == null ? "" : note.flds).split("\x1f");
                    }
                });
            }
            var cardDecks = {};
            var cards = database.table("cards");
            if (cards) {
                cards.rows.forEach(function (card) {
                    if (card.did != null) {
                        cardDecks[String(card.did)] = (cardDecks[String(card.did)] || 0) + 1;
                    }
                });
            }
            var models = [];
            var rawModels = collection.modelsText ? JSON.parse(collection.modelsText) : null;
            if (rawModels && typeof rawModels === "object" && !Array.isArray(rawModels)) {
                Object.keys(rawModels).forEach(function (key) {
                    var model = rawModels[key];
                    if (!model || typeof model !== "object" || Array.isArray(model)) {
                        return;
                    }
                    var modelId;
                    try {
                        modelId = strictInt(model.id);
                    } catch (error) {
                        return;
                    }
                    var fields = model.flds || [];
                    var names = [];
                    fields.forEach(function (entry) {
                        if (entry && typeof entry === "object" && !Array.isArray(entry)) {
                            names.push(String(entry.name == null ? "" : entry.name));
                        }
                    });
                    var detectedModel = supported[modelId];
                    var suggestedFront = detectedModel ? detectedModel.frontIndexes.slice()
                        : (names.length ? [0] : []);
                    var suggestedBack = detectedModel ? detectedModel.backIndexes.slice()
                        : suggestBack(names, samples[modelId] || []);
                    models.push({
                        id: modelId,
                        name: String(model.name == null ? "Unnamed" : model.name),
                        fields: names,
                        kind: detectedModel ? detectedModel.kind : "unknown",
                        suggested_front: suggestedFront,
                        suggested_back: suggestedBack,
                        sample: samples[modelId] || [],
                    });
                });
            }
            var deckNames = {};
            if (decks && typeof decks === "object" && !Array.isArray(decks)) {
                Object.keys(decks).forEach(function (deckId) {
                    var rawDeck = decks[deckId];
                    if (rawDeck && typeof rawDeck === "object" && !Array.isArray(rawDeck)) {
                        deckNames[deckId] = String(rawDeck.name || ("Deck " + deckId));
                    }
                });
            }
            var ranked = Object.keys(deckNames).sort(function (a, b) {
                return (cardDecks[b] || 0) - (cardDecks[a] || 0) || compareText(deckNames[a], deckNames[b]);
            });
            var titleDecks = Object.keys(deckNames).filter(function (deckId) {
                return (cardDecks[deckId] || 0) > 0;
            }).map(function (deckId) {
                return [deckNames[deckId], cardDecks[deckId], Number(deckId)];
            });
            var stem = self.archive.fileName.replace(/\.[^.]*$/, "");
            return {
                title: stem,
                file_name: self.archive.fileName,
                deck_names: ranked.map(function (deckId) { return deckNames[deckId]; }),
                suggested_title: titleForDecks(titleDecks),
                models: models,
                unsupported_models: unsupported.slice().sort(compareText),
            };
        });
    };

    // Compare by code point, as Python does, so both converters order names
    // with emoji or other astral characters the same way.
    function compareText(a, b) {
        var x = Array.from(a);
        var y = Array.from(b);
        for (var i = 0; i < x.length && i < y.length; i++) {
            var diff = x[i].codePointAt(0) - y[i].codePointAt(0);
            if (diff) {
                return diff < 0 ? -1 : 1;
            }
        }
        return x.length < y.length ? -1 : x.length > y.length ? 1 : 0;
    }

    function compareDigits(a, b) {
        a = a.replace(/^0+/, "");
        b = b.replace(/^0+/, "");
        return a.length !== b.length ? (a.length < b.length ? -1 : 1) : compareText(a, b);
    }

    // Orders "第2章" before "第10章"; port of _natural_key.
    function compareNatural(a, b) {
        var x = a.split(/([0-9]+)/).filter(Boolean);
        var y = b.split(/([0-9]+)/).filter(Boolean);
        for (var i = 0; i < x.length && i < y.length; i++) {
            var xDigits = /^[0-9]/.test(x[i]);
            var yDigits = /^[0-9]/.test(y[i]);
            var diff = xDigits !== yDigits ? (xDigits ? -1 : 1)
                : xDigits ? compareDigits(x[i], y[i]) : compareText(x[i], y[i]);
            if (diff) {
                return diff;
            }
        }
        return x.length < y.length ? -1 : x.length > y.length ? 1 : 0;
    }

    function compareDecks(nameA, idA, nameB, idB) {
        return compareNatural(nameA, nameB) || compareText(nameA, nameB) || idA - idB;
    }

    // Pack title from [name, card count, id] of the decks that hold cards;
    // port of _title_for_decks.
    function titleForDecks(decks) {
        if (!decks.length) {
            return "";
        }
        if (decks.length > 1) {
            var paths = decks.map(function (deck) { return deck[0].split("::"); });
            var shortest = Math.min.apply(null, paths.map(function (parts) { return parts.length; }));
            var common = [];
            for (var i = 0; i < shortest; i++) {
                var part = paths[0][i];
                if (paths.some(function (parts) { return parts[i] !== part; })) {
                    break;
                }
                common.push(part);
            }
            var prefix = common.join("::").trim();
            if (prefix) {
                return prefix;
            }
        }
        return decks.slice().sort(function (a, b) {
            return b[1] - a[1] || compareText(a[0], b[0]) || a[2] - b[2];
        })[0][0];
    }

    function isReverse(model, cardOrd) {
        return model.kind === "short_answer" && (model.reverseOrds || []).indexOf(cardOrd) >= 0;
    }

    function importsTemplate(model, cardOrd) {
        // A cloze note's card ord is its cloze number minus one, not a second
        // template; a reverse template swaps front and back.
        return model.kind === "cloze" || cardOrd === 0 || isReverse(model, cardOrd);
    }

    // One Anki card as pack card fields, plus whether it refers to media; or
    // the reason it is skipped. The Android app uses this too.
    function convertCard(model, fields, cardOrd, mediaCatalog) {
        if (!importsTemplate(model, cardOrd)) {
            return "non_primary_template";
        }
        var reverse = isReverse(model, cardOrd);
        var cardHasMedia = false;
        var frontImages, backImages, front, back, cardFields;
        var frontSources, backSources, rawFront, rawBack;
        var optionsFrom = "";
        if (model.kind === "cloze") {
            var rendered = clozeCard(fields, model, cardOrd + 1);
            if (typeof rendered === "string") {
                return rendered;
            }
            frontSources = rendered.frontSources;
            backSources = rendered.backSources;
            rawFront = frontSources.join("");
            rawBack = backSources.join("");
            cardHasMedia = hasMedia(rawFront) || hasMedia(rawBack);
            frontImages = imageRefs(rawFront, mediaCatalog);
            backImages = imageRefs(rawBack, mediaCatalog);
            if (!rendered.front && !frontImages.length) {
                return "empty_front";
            }
            if (!rendered.back && !backImages.length) {
                return "empty_back";
            }
            cardFields = { type: "short_answer", front: rendered.front, back: rendered.back };
            if (rendered.expected.length === 1) {
                cardFields.expected_answers = rendered.expected;
            }
        } else if (model.kind === "choice") {
            frontSources = fieldsAt(fields, model.frontIndexes);
            backSources = fieldsAt(fields, model.backIndexes);
            rawFront = frontSources.join("");
            rawBack = backSources.join("");
            cardHasMedia = hasMedia(rawFront) || hasMedia(rawBack);
            frontImages = imageRefs(rawFront, mediaCatalog);
            backImages = imageRefs(rawBack, mediaCatalog);
            front = joinedText(fields, model.frontIndexes);
            var packed = model.packedOptionsIndex !== null;
            var rawOptions = packed
                ? packedOptionParts(field(fields, model.packedOptionsIndex))
                : model.optionIndexes.map(function (index) { return extractField(fields, index); });
            cardHasMedia = cardHasMedia || rawOptions.some(hasMedia);
            var everyOption = optionsWithImages(rawOptions, frontImages, mediaCatalog);
            var kept = [];
            everyOption.forEach(function (option, position) {
                if (option) {
                    kept.push(position);
                }
            });
            var options = kept.map(function (position) { return everyOption[position]; });
            optionsFrom = kept.map(function (position) { return rawOptions[position]; });
            // The answer counts all options, also those that are left out.
            var correct = correctIndices(field(fields, model.correctIndex), everyOption, packed)
                .map(function (position) { return kept.indexOf(position); });
            if (correct.indexOf(-1) >= 0) {
                correct = [];
            }
            var backParts = [];
            for (var bi = 0; bi < model.backIndexes.length; bi++) {
                var index = model.backIndexes[bi];
                var part;
                if (model.correctIndex !== null && index === model.correctIndex) {
                    part = correct.map(function (position) {
                        return optionLabel(position) + ". " + options[position];
                    }).join("、");
                } else {
                    part = clean(field(fields, index));
                }
                if (part) {
                    backParts.push(part);
                }
            }
            back = backParts.join("\n");
            if (!front && !frontImages.length) {
                return "empty_front";
            }
            if (options.filter(function (option) { return option !== MISSING_IMAGE; }).length < 2) {
                return "not_enough_options";
            }
            if (!correct.length) {
                return "unreadable_correct_answer";
            }
            if (!back) {
                back = "Correct option(s): " + correct.map(optionLabel).join(", ");
            }
            var mode = model.forcedMultiple || correct.length > 1 ? "multiple" : "single";
            cardFields = {
                type: "choice", mode: mode, front: front, back: back,
                options: options, correct_indices: correct,
            };
        } else {
            var frontIndexes = reverse ? model.backIndexes : model.frontIndexes;
            var backIndexes = reverse ? model.frontIndexes : model.backIndexes;
            frontSources = fieldsAt(fields, frontIndexes);
            backSources = fieldsAt(fields, backIndexes);
            rawFront = frontSources.join("");
            rawBack = backSources.join("");
            cardHasMedia = hasMedia(rawFront) || hasMedia(rawBack);
            frontImages = imageRefs(rawFront, mediaCatalog);
            backImages = imageRefs(rawBack, mediaCatalog);
            front = joinedText(fields, frontIndexes);
            back = joinedText(fields, backIndexes);
            // A side may be only images; it still needs one or the other.
            if (!front && !frontImages.length) {
                return "empty_front";
            }
            if (!back && !backImages.length) {
                return "empty_back";
            }
            var embedded = embeddedChoice(front, back);
            if (embedded) {
                optionsFrom = front;
                cardFields = {
                    type: "choice",
                    mode: embedded[2].length > 1 ? "multiple" : "single",
                    front: embedded[0], back: back,
                    options: embedded[1], correct_indices: embedded[2],
                };
            } else {
                cardFields = { type: "short_answer", front: front, back: back };
                var typed = !reverse && model.typeAnswerIndex != null
                    ? clean(field(fields, model.typeAnswerIndex)) : null;
                if (typed) {
                    cardFields.expected_answers = [typed];
                }
            }
        }

        if (frontImages.length) {
            cardFields.front_images = frontImages;
        }
        if (backImages.length) {
            cardFields.back_images = backImages;
        }
        addMarks(cardFields, frontSources, backSources, optionsFrom);
        return { fields: cardFields, hasMedia: cardHasMedia };
    }

    function importFromDatabase(archive, database, options) {
        options = options || {};
        var ai = options.ai || {};
        var fieldMapping = options.fieldMapping || null;
        var title = options.title;

        var collection = readCollectionJson(database);
        if (collection.decksError) {
            throw AnkiError("collection decks JSON is invalid: invalid JSON");
        }
        if (collection.decks === null || typeof collection.decks !== "object" || Array.isArray(collection.decks)) {
            throw AnkiError("collection decks are not an object");
        }
        var decks = collection.decks;
        var detected = detectModels(collection.modelsText, fieldMapping);
        var supported = detected[0];
        var unsupported = detected[1];

        return archive.mediaCatalog().then(function (mediaCatalog) {
            var rows = collectRows(database);

            var skipped = {};
            function bump(reason) {
                skipped[reason] = (skipped[reason] || 0) + 1;
            }
            var cards = [];
            var mediaCards = 0;
            var mediaFiles = {};
            var deckNames = new Map();
            var deckCards = new Map();
            var deckMap = new Map();
            for (var r = 0; r < rows.length; r++) {
                var row = rows[r];
                var model = row.modelId != null ? supported[row.modelId] : undefined;
                if (!model) {
                    bump("unsupported_model");
                    continue;
                }
                var cardOrd = row.cardOrd || 0;
                if (!importsTemplate(model, cardOrd)) {
                    bump("non_primary_template");
                    continue;
                }
                var sourceDeck = row.originalDeckId || row.deckId;
                if (sourceDeck == null || deckName(decks, sourceDeck) === null) {
                    bump("missing_deck");
                    continue;
                }
                var fields = String(row.fields == null ? "" : row.fields).split("\x1f");
                var converted = convertCard(model, fields, cardOrd, mediaCatalog);
                if (typeof converted === "string") {
                    bump(converted);
                    continue;
                }
                var cardFields = converted.fields;

                var deviceDeckId;
                if (deckMap.has(sourceDeck)) {
                    deviceDeckId = deckMap.get(sourceDeck);
                } else {
                    deviceDeckId = deckMap.size + 1;
                    deckMap.set(sourceDeck, deviceDeckId);
                }
                var cardId = cards.length + 1;
                cards.push({
                    id: cardId,
                    source_card_id: row.cardId,
                    source_note_id: row.noteId,
                    deck_id: deviceDeckId,
                    tags: parseTags(row.tags),
                    type: cardFields.type,
                    mode: cardFields.mode,
                    front: cardFields.front,
                    back: cardFields.back,
                    options: cardFields.options,
                    correct_indices: cardFields.correct_indices,
                    expected_answers: cardFields.expected_answers,
                    front_images: cardFields.front_images,
                    back_images: cardFields.back_images,
                    front_marks: cardFields.front_marks,
                    back_marks: cardFields.back_marks,
                    options_marks: cardFields.options_marks,
                });
                if (converted.hasMedia) {
                    mediaCards += 1;
                }
                (cardFields.front_images || []).concat(cardFields.back_images || []).forEach(function (image) {
                    mediaFiles[image.name] = true;
                });
                deckNames.set(deviceDeckId, deckName(decks, sourceDeck) || ("Deck " + sourceDeck));
                if (!deckCards.has(deviceDeckId)) {
                    deckCards.set(deviceDeckId, []);
                }
                deckCards.get(deviceDeckId).push(cardId);
            }

            var skippedKeys = Object.keys(skipped).sort();
            var skippedReasons = {};
            skippedKeys.forEach(function (key) { skippedReasons[key] = skipped[key]; });
            if (!cards.length) {
                var detail = skippedKeys.map(function (key) {
                    return key + "=" + skipped[key];
                }).join(", ");
                var error = AnkiError(
                    "no importable cards in this .apkg (all notes were skipped or unsupported)" +
                    (detail ? ": " + detail : ""));
                error.report = {
                    total_cards: rows.length,
                    skipped_reasons: skippedReasons,
                    unsupported_models: unsupported.slice().sort(compareText),
                };
                throw error;
            }
            var orderedDecks = Array.from(deckNames.keys()).sort(function (a, b) {
                return compareDecks(deckNames.get(a), a, deckNames.get(b), b);
            }).map(function (deckId) {
                return { id: deckId, name: deckNames.get(deckId), card_ids: deckCards.get(deckId) };
            });
            var packTitle = (title || "").trim()
                || titleForDecks(Array.from(deckNames.keys()).map(function (deckId) {
                    return [deckNames.get(deckId), deckCards.get(deckId).length, deckId];
                }))
                || archive.fileName.replace(/\.[^.]*$/, "");
            var pack = {
                format: FORMAT_NAME,
                version: FORMAT_VERSION,
                title: packTitle,
                source: { type: "anki_apkg", file_name: archive.fileName },
                ai: ai,
                decks: orderedDecks,
                cards: cards,
                report: {
                    total_cards: rows.length,
                    imported_cards: cards.length,
                    skipped_cards: skippedKeys.reduce(function (sum, key) { return sum + skipped[key]; }, 0),
                    skipped_reasons: skippedReasons,
                    unsupported_models: unsupported.slice().sort(compareText),
                    scheduling: "reset_to_new",
                    html_conversion: "plain_text",
                    media_cards: mediaCards,
                    media_files: Object.keys(mediaFiles).length,
                },
            };
            return fillImageSizes(archive, mediaCatalog, cards).then(function () { return pack; });
        });
    }

    // Both start inside a promise so a synchronous throw (a wrong file
    // name, a new-format export) reaches the caller's .catch.
    function importApkg(fileBytes, fileName, options) {
        return Promise.resolve().then(function () {
            var archive = new ApkgArchive(fileBytes, fileName);
            return archive.readCollection().then(function (database) {
                return importFromDatabase(archive, database, options);
            });
        });
    }

    function inspectApkg(fileBytes, fileName) {
        return Promise.resolve().then(function () {
            return new ApkgInspector(new ApkgArchive(fileBytes, fileName)).read();
        });
    }

    // ------------------------------------------------------------------
    // Pack validation (port of kindle_cards.validate_package)
    // ------------------------------------------------------------------

    function text(value, label, required) {
        if (typeof value !== "string") {
            if (value == null && !required) {
                return "";
            }
            throw PackageError(label + " must be text");
        }
        value = value.trim();
        if (required && !value) {
            throw PackageError(label + " must not be empty");
        }
        return value;
    }

    function positiveInt(value, label) {
        if (typeof value === "boolean") {
            throw PackageError(label + " must be an integer");
        }
        var number = typeof value === "number" ? value
            : /^[-+]?\d+$/.test(String(value).trim()) ? Number(String(value).trim())
            : NaN;
        if (!isFinite(number)) {
            throw PackageError(label + " must be an integer");
        }
        number = Math.trunc(number);
        if (number < 1) {
            throw PackageError(label + " must be positive");
        }
        return number;
    }

    function mediaRefs(raw, label) {
        if (raw == null) {
            return [];
        }
        if (!Array.isArray(raw) || raw.length > MAX_IMAGES_PER_CARD) {
            throw PackageError(label + " must contain at most " + MAX_IMAGES_PER_CARD + " images");
        }
        var result = [];
        for (var i = 0; i < raw.length; i++) {
            var item = raw[i];
            var index = i + 1;
            var name, width, height;
            if (typeof item === "string") {
                name = text(item, label + " image " + index, true);
                width = 600;
                height = 400;
            } else if (item && typeof item === "object" && !Array.isArray(item)) {
                name = text(item.name, label + " image " + index + " name", true);
                width = item.width == null ? 600 : positiveInt(item.width, label + " image " + index + " width");
                height = item.height == null ? 400 : positiveInt(item.height, label + " image " + index + " height");
            } else {
                throw PackageError(label + " image " + index + " must be an object");
            }
            if (name === "." || name === ".." || name.indexOf("/") >= 0 || name.indexOf("\\") >= 0) {
                throw PackageError(label + " image " + index + " name must be a plain filename");
            }
            result.push({ name: name, width: width, height: height });
        }
        return result;
    }

    // [start, length, kind] in characters (code points) of `value`.
    function marksOf(raw, value, label, kinds) {
        if (raw == null) {
            return [];
        }
        if (!Array.isArray(raw) || raw.length > MAX_MARKS) {
            throw PackageError(label + " must be a list of at most " + MAX_MARKS + " marks");
        }
        var size = Array.from(value).length;
        return raw.map(function (mark) {
            if (!Array.isArray(mark) || mark.length !== 3 || !Number.isInteger(mark[0]) ||
                    !Number.isInteger(mark[1]) || mark[0] < 0 || mark[1] < 1 ||
                    mark[0] + mark[1] > size || (kinds || ["b", "sup", "sub"]).indexOf(mark[2]) < 0) {
                throw PackageError(label + " has an invalid mark");
            }
            return mark.slice();
        });
    }

    function validateAi(raw) {
        if (raw == null) {
            return {};
        }
        if (typeof raw !== "object" || Array.isArray(raw)) {
            throw PackageError("ai must be an object");
        }
        var allowed = ["endpoint", "model", "system_prompt", "profile_id", "api_key"];
        var unknown = Object.keys(raw).filter(function (key) {
            return allowed.indexOf(key) < 0;
        }).sort();
        if (unknown.length) {
            throw PackageError(
                "ai has unsupported fields; use the canonical api_key field for credentials");
        }
        var result = {};
        allowed.forEach(function (field) {
            var value = raw[field];
            if (value != null) {
                result[field] = text(value, "ai." + field, true);
            }
        });
        if ("endpoint" in result &&
            result.endpoint.indexOf("http://") !== 0 && result.endpoint.indexOf("https://") !== 0) {
            throw PackageError("ai.endpoint must use http:// or https://");
        }
        return result;
    }

    function validatePackage(pack) {
        if (!pack || typeof pack !== "object" || Array.isArray(pack)) {
            throw PackageError("package must be an object");
        }
        if ((pack.format !== "kindle-anki" && pack.format !== "folo-kindle-anki") || pack.version !== 1) {
            throw PackageError(
                "unsupported Kindle pack format " + JSON.stringify(pack.format) +
                " version " + JSON.stringify(pack.version));
        }
        var title = text(pack.title == null ? "Untitled deck" : pack.title, "title", true);
        var mediaDir = pack.media_dir;
        if (mediaDir != null) {
            mediaDir = text(mediaDir, "media_dir", true);
            if (mediaDir.indexOf("/") >= 0 || mediaDir.indexOf("\\") >= 0 ||
                mediaDir === "." || mediaDir === "..") {
                throw PackageError("media_dir must be a relative directory name");
            }
        }
        var rawDecks = pack.decks;
        var rawCards = pack.cards;
        if (!Array.isArray(rawDecks) || !Array.isArray(rawCards)) {
            throw PackageError("package must contain decks and cards arrays");
        }
        if (rawCards.length > MAX_CARDS) {
            throw PackageError("package has more than " + MAX_CARDS + " cards");
        }

        var decks = [];
        var deckIds = {};
        rawDecks.forEach(function (rawDeck, index) {
            var number = index + 1;
            if (!rawDeck || typeof rawDeck !== "object" || Array.isArray(rawDeck)) {
                throw PackageError("deck " + number + " must be an object");
            }
            var deckId = positiveInt(rawDeck.id, "deck " + number + " id");
            if (deckId in deckIds) {
                throw PackageError("duplicate deck id " + deckId);
            }
            deckIds[deckId] = true;
            var cardIds = (rawDeck.card_ids || []).map(function (cardId) {
                if (typeof cardId === "number" && isFinite(cardId)) {
                    return Math.trunc(cardId);
                }
                throw PackageError("deck " + deckId + " card_ids must be integers");
            });
            decks.push({
                id: deckId,
                name: text(rawDeck.name == null ? "Deck " + deckId : rawDeck.name, "deck " + deckId + " name", true),
                card_ids: cardIds,
            });
        });

        var cards = [];
        var cardIdsSeen = {};
        rawCards.forEach(function (rawCard, index) {
            var number = index + 1;
            if (!rawCard || typeof rawCard !== "object" || Array.isArray(rawCard)) {
                throw PackageError("card " + number + " must be an object");
            }
            var cardId = positiveInt(rawCard.id, "card " + number + " id");
            var deckId = positiveInt(rawCard.deck_id, "card " + cardId + " deck_id");
            if (cardId in cardIdsSeen) {
                throw PackageError("duplicate card id " + cardId);
            }
            if (!(deckId in deckIds)) {
                throw PackageError("card " + cardId + " refers to unknown deck " + deckId);
            }
            cardIdsSeen[cardId] = true;

            var cardType = rawCard.type;
            if (cardType !== "short_answer" && cardType !== "choice") {
                throw PackageError("card " + cardId + " type must be one of choice, short_answer");
            }
            var images = {};
            ["front_images", "back_images"].forEach(function (field) {
                images[field] = mediaRefs(rawCard[field], "card " + cardId + " " + field);
            });
            // A side's text may be empty only when that side has images.
            var card = {
                id: cardId,
                deck_id: deckId,
                type: cardType,
                front: text(rawCard.front, "card " + cardId + " front", !images.front_images.length),
                back: text(rawCard.back, "card " + cardId + " back", !images.back_images.length),
                tags: (rawCard.tags || []).map(function (tag) { return String(tag); }),
            };
            ["front_images", "back_images"].forEach(function (field) {
                if (images[field].length) {
                    card[field] = images[field];
                }
            });
            ["front", "back"].forEach(function (side) {
                var marks = marksOf(rawCard[side + "_marks"], card[side], "card " + cardId + " " + side + "_marks");
                if (marks.length) {
                    card[side + "_marks"] = marks;
                }
            });
            if (cardType === "short_answer") {
                var expected = rawCard.expected_answers == null ? [] : rawCard.expected_answers;
                if (!Array.isArray(expected)) {
                    throw PackageError("card " + cardId + " expected_answers must be an array");
                }
                card.expected_answers = expected.map(function (answer) {
                    return text(answer, "card " + cardId + " expected answer", true);
                });
            } else {
                var mode = rawCard.mode;
                if (mode !== "single" && mode !== "multiple") {
                    throw PackageError("card " + cardId + " choice mode must be single or multiple");
                }
                var options = rawCard.options;
                if (!Array.isArray(options) || options.length < 2 || options.length > MAX_OPTIONS) {
                    throw PackageError("card " + cardId + " must have between 2 and " + MAX_OPTIONS + " options");
                }
                card.mode = mode;
                card.options = options.map(function (option, optionIndex) {
                    return text(option, "card " + cardId + " option " + (optionIndex + 1), true);
                });
                var rawMarks = rawCard.options_marks;
                if (rawMarks != null) {
                    if (!Array.isArray(rawMarks) || rawMarks.length !== options.length) {
                        throw PackageError("card " + cardId + " options_marks needs one list per option");
                    }
                    var optionMarks = rawMarks.map(function (item, optionIndex) {
                        return marksOf(item, card.options[optionIndex], "card " + cardId + " options_marks", ["sup", "sub"]);
                    });
                    if (optionMarks.some(function (marks) { return marks.length; })) {
                        card.options_marks = optionMarks;
                    }
                }
                var correct = rawCard.correct_indices;
                if (!Array.isArray(correct) || !correct.length) {
                    throw PackageError("card " + cardId + " needs correct_indices");
                }
                var invalid = correct.some(function (index) {
                    return typeof index === "boolean" || !isFinite(index) ||
                        Math.trunc(index) !== index || index < 0 || index >= options.length;
                });
                if (invalid) {
                    throw PackageError("card " + cardId + " has an invalid correct index");
                }
                var unique = new Set(correct);
                if (unique.size !== correct.length) {
                    throw PackageError("card " + cardId + " has duplicate correct indices");
                }
                if (mode === "single" && correct.length !== 1) {
                    throw PackageError("card " + cardId + " single choice needs one correct index");
                }
                card.correct_indices = correct.slice();
            }
            ["source_card_id", "source_note_id"].forEach(function (field) {
                if (field in rawCard) {
                    card[field] = rawCard[field];
                }
            });
            cards.push(card);
        });

        var ai = validateAi(pack.ai);
        var normalizedDecks = decks.map(function (deck) {
            return {
                id: deck.id,
                name: deck.name,
                card_ids: cards.filter(function (card) { return card.deck_id === deck.id; })
                    .map(function (card) { return card.id; }),
            };
        });
        var normalized = {
            format: FORMAT_NAME,
            version: FORMAT_VERSION,
            title: title,
            source: "source" in pack ? pack.source : { type: "manual" },
            ai: ai,
            decks: normalizedDecks,
            cards: cards,
        };
        if (mediaDir != null) {
            normalized.media_dir = mediaDir;
        }
        return normalized;
    }

    // ------------------------------------------------------------------
    // JSON serialisation matching json.dumps(..., sort_keys=True, indent=2)
    // ------------------------------------------------------------------

    function dumpsSorted(value, level) {
        level = level || 0;
        var indent = new Array(level * 2 + 1).join(" ");
        var inner = new Array((level + 1) * 2 + 1).join(" ");
        if (value === null) {
            return "null";
        }
        var type = typeof value;
        if (type === "boolean") {
            return value ? "true" : "false";
        }
        if (type === "number") {
            return Number.isInteger(value) ? String(value) : String(value);
        }
        if (type === "string") {
            return JSON.stringify(value);
        }
        if (Array.isArray(value)) {
            if (!value.length) {
                return "[]";
            }
            return "[\n" + value.map(function (item) {
                return inner + dumpsSorted(item, level + 1);
            }).join(",\n") + "\n" + indent + "]";
        }
        var keys = Object.keys(value).sort();
        if (!keys.length) {
            return "{}";
        }
        return "{\n" + keys.map(function (key) {
            return inner + JSON.stringify(key) + ": " + dumpsSorted(value[key], level + 1);
        }).join(",\n") + "\n" + indent + "}";
    }

    // ------------------------------------------------------------------
    // Bundle writing (port of kindle_bundle.write_kindle_bundle)
    // ------------------------------------------------------------------

    var WINDOWS_RESERVED = {};
    ["CON", "PRN", "AUX", "NUL",
        "COM1", "COM2", "COM3", "COM4", "COM5", "COM6", "COM7", "COM8", "COM9",
        "LPT1", "LPT2", "LPT3", "LPT4", "LPT5", "LPT6", "LPT7", "LPT8", "LPT9"]
        .forEach(function (name) { WINDOWS_RESERVED[name] = true; });

    function safeStem(title, fallback) {
        var cleaned = String(title == null ? "" : title)
            .replace(/[\\/:*?"<>|\x00-\x1f]+/g, " ");
        cleaned = cleaned.replace(/\s+/g, " ").trim()
            .replace(/^[. ]+/, "").replace(/[. ]+$/, "");
        if (!cleaned) {
            return fallback || "kindle-anki";
        }
        if (cleaned.toUpperCase() in WINDOWS_RESERVED) {
            cleaned = "_" + cleaned;
        }
        cleaned = cleaned.slice(0, 80).replace(/[. ]+$/, "");
        return cleaned || fallback || "kindle-anki";
    }

    function packStem(fileName) {
        var name = String(fileName || "").split("/").pop().split("\\").pop();
        var suffixes = [PACK_SUFFIX, ".folo-kindle.json", ".kindle-anki", ".folo-kindle"];
        for (var i = 0; i < suffixes.length; i++) {
            if (name.slice(-suffixes[i].length) === suffixes[i]) {
                return name.slice(0, name.length - suffixes[i].length);
            }
        }
        var dot = name.lastIndexOf(".");
        return dot > 0 ? name.slice(0, dot) : name;
    }

    function writeKindleBundle(pack, archive, options) {
        options = options || {};
        var stem = safeStem(String(pack.title || "").trim(),
            packStem(options.fileName));
        var mediaName = stem + MEDIA_SUFFIX;
        var working = {};
        Object.keys(pack).forEach(function (key) { working[key] = pack[key]; });
        working.media_dir = mediaName;
        var normalized = validatePackage(working);
        if (normalized.ai && typeof normalized.ai === "object") {
            delete normalized.ai.api_key;
        }
        var jsonName = stem + PACK_SUFFIX;
        var jsonBytes = dumpsSorted(normalized) + "\n";

        var references = {};
        normalized.cards.forEach(function (card) {
            ["front_images", "back_images"].forEach(function (field) {
                (card[field] || []).forEach(function (image) {
                    references[image.name] = true;
                });
            });
        });
        return archive.mediaCatalog().then(function (catalog) {
            var byOutputName = {};
            Object.keys(catalog).forEach(function (sourceName) {
                var asset = catalog[sourceName];
                byOutputName[asset.name] = asset;
            });
            var names = Object.keys(references).sort();
            var reads = [];
            names.forEach(function (name) {
                var asset = byOutputName[name];
                if (asset) {
                    reads.push(archive.readFile(asset.archiveName).then(function (data) {
                        return { name: name, data: data };
                    }));
                }
            });
            return Promise.all(reads);
        }).then(function (media) {
            var total = 0;
            media.forEach(function (file) { total += file.data.length; });
            if (total > K.MAX_ZIP_ENTRY_BYTES * 4) {
                throw AnkiError("extracted media exceeds the total size limit");
            }
            media.sort(function (a, b) { return a.name < b.name ? -1 : a.name > b.name ? 1 : 0; });
            var writer = new K.ZipWriter();
            writer.add(jsonName, jsonBytes);
            media.forEach(function (file) {
                writer.add(mediaName + "/" + file.name, file.data);
            });
            return {
                stem: stem,
                jsonName: jsonName,
                mediaName: mediaName,
                zipName: stem + ZIP_SUFFIX,
                zipBytes: writer.finish(),
                extracted: media.length,
                cards: normalized.cards.length,
            };
        });
    }

    return {
        AnkiError: AnkiError,
        PackageError: PackageError,
        FORMAT_NAME: FORMAT_NAME,
        FORMAT_VERSION: FORMAT_VERSION,
        htmlToText: htmlToText,
        formulasToHtml: formulasToHtml,
        decodeEntities: decodeEntities,
        detectModels: detectModels,
        convertCard: convertCard,
        clean: clean,
        addMarks: addMarks,
        imageRefs: imageRefs,
        correctIndices: correctIndices,
        embeddedChoice: embeddedChoice,
        packedOptions: packedOptions,
        renderCloze: renderCloze,
        safeStem: safeStem,
        packStem: packStem,
        validatePackage: validatePackage,
        dumpsSorted: dumpsSorted,
        openArchive: function (fileBytes, fileName) {
            return new ApkgArchive(fileBytes, fileName);
        },
        importApkg: importApkg,
        inspectApkg: inspectApkg,
        writeKindleBundle: writeKindleBundle,
    };
});
