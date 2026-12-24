// Kindle Anki for Android. Copyright (c) 2026 yizhixiaoheigou.
// License: AGPL-3.0-or-later.
//
// Cards as AnkiDroid rendered them -> pack card fields. The JavaScript
// counterpart of Engine._content in anki-addon/kindle_anki_sync/engine.py,
// built on the browser converter's rules (convert.js). Works on text only:
// nothing from a card is ever put into a page.
(function (root, factory) {
    "use strict";
    if (typeof module !== "undefined" && module.exports) {
        module.exports = factory(require("../../../../../plugin/kindleanki.koplugin/web/convert.js"));
    } else {
        root.KindleAnkiCards = factory(root.KindleAnkiConvert);
    }
})(typeof self !== "undefined" ? self : this, function (C) {
    "use strict";

    var STYLE_OR_SCRIPT = /<\s*(style|script)\b[\s\S]*?<\s*\/\s*\1\s*>/gi;
    var AV_TAG = /\[anki:[^\]]*\]/g;
    var TYPE_BOX = /\[\[type:([^\]]+)\]\]/;
    // Pictures on the internet: a Kindle does not fetch them.
    var REMOTE_IMAGE = /<\s*img\b[^>]*\bsrc\s*=\s*["']?\s*(?:https?:|data:|\/\/)[^>]*>/gi;
    var ANSWER_RULE = /<\s*hr\b[^>]*\bid\s*=\s*["']?answer["']?[^>]*>/i;

    // `lookUp(name)` returns {name, width, height}, null for a file that is
    // not there, or undefined when the app may not read AnkiDroid's pictures.
    function makeCatalog(lookUp) {
        var known = Object.create(null);
        var state = { blocked: false, missed: false };
        state.files = new Proxy({}, {
            get: function (target, name) {
                if (typeof name !== "string" || !name) {
                    return undefined;
                }
                if (!(name in known)) {
                    known[name] = lookUp(name);
                }
                if (known[name] === undefined) {
                    state.blocked = true;
                } else if (!known[name]) {
                    state.missed = true;
                }
                return known[name] || undefined;
            },
        });
        return state;
    }

    function plain(html) {
        return C.clean(html) || "";
    }

    function rendered(card, names, values, files) {
        var question = card.question.replace(STYLE_OR_SCRIPT, "");
        var answer = card.answer.replace(STYLE_OR_SCRIPT, "");
        var rule = ANSWER_RULE.exec(answer);
        if (rule) {
            answer = answer.slice(rule.index + rule[0].length);
        } else if (answer.indexOf(question) === 0) {
            answer = answer.slice(question.length);
        }
        var typed = TYPE_BOX.exec(question);
        var allBoxes = new RegExp(TYPE_BOX.source, "g");
        question = question.replace(allBoxes, "").replace(AV_TAG, " ");
        answer = answer.replace(allBoxes, "").replace(AV_TAG, " ");
        var front = plain(question), back = plain(answer);
        var frontImages = C.imageRefs(question, files);
        var backImages = C.imageRefs(answer, files);
        var expected = "";
        if (typed && names.indexOf(typed[1]) >= 0) {
            expected = plain(values[names.indexOf(typed[1])] || "");
            back = back || expected;
        }
        if (!front && !frontImages.length) {
            return "empty_front";
        }
        if (!back && !backImages.length) {
            return "empty_back";
        }
        var fields = { type: "short_answer", front: front, back: back };
        var embedded = C.embeddedChoice(front, back, [question], [answer]);
        if (embedded) {
            fields = {
                type: "choice",
                mode: embedded[2].length > 1 ? "multiple" : "single",
                front: embedded[0], back: back,
                options: embedded[1], correct_indices: embedded[2],
            };
        } else if (expected) {
            fields.expected_answers = [expected];
        }
        if (frontImages.length) {
            fields.front_images = frontImages;
        }
        if (backImages.length) {
            fields.back_images = backImages;
        }
        C.addMarks(fields, [question], [answer], embedded ? front : "");
        return fields;
    }

    // Choice notes keep their tappable options and clozes their marks;
    // everything else is what the owner's own template shows.
    function content(card, model, names, files) {
        var values = card.fields.split("\x1f");
        var reason = null;
        var converted;
        if (model && (model.kind === "choice" || model.kind === "cloze")) {
            converted = C.convertCard(model, values, card.ord, files);
            if (typeof converted !== "string") {
                return converted.fields;
            }
            reason = converted;
            if (reason === "image_occlusion") {
                return reason;
            }
        }
        var shown = rendered(card, names, values, files);
        if (typeof shown !== "string") {
            return shown;
        }
        if (model && reason === null) {
            converted = C.convertCard(model, values, card.ord, files);
            if (typeof converted !== "string") {
                return converted.fields;
            }
        }
        return reason || shown;
    }

    // `missed`, if given, gets for every card whether a picture was not there.
    function convertCards(cards, models, lookUp, missed) {
        var supported = {};
        if (Object.keys(models).length) {
            supported = C.detectModels(JSON.stringify(models))[0];
        }
        var catalog = makeCatalog(lookUp);
        return cards.map(function (raw) {
            var card = { ord: raw.ord, model: raw.model };
            ["question", "answer", "fields"].forEach(function (part) {
                card[part] = raw[part].replace(REMOTE_IMAGE, " ");
            });
            var type = models[card.model];
            var names = type ? type.flds.map(function (field) { return field.name; }) : [];
            catalog.blocked = catalog.missed = false;
            var result;
            try {
                result = content(card, supported[card.model], names, catalog.files);
            } catch (error) {
                result = "failed";
            }
            if (missed) {
                missed.push(catalog.missed);
            }
            // A question whose picture is missing must not be asked.
            return catalog.blocked ? "images_not_readable" : result;
        });
    }

    return { convertCards: convertCards };
});
