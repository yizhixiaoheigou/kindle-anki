// Runs the Android app's cards.js on cards given as JSON on stdin.
"use strict";
const path = require("path");
const cards = require(path.join(__dirname, "../../android/app/src/main/assets/cards.js"));
const input = JSON.parse(require("fs").readFileSync(0, "utf8"));
const pictures = input.pictures; // null: the app may not read them
const result = cards.convertCards(input.cards, input.models, function (name) {
    if (pictures === null) {
        return undefined;
    }
    return Object.prototype.hasOwnProperty.call(pictures, name) ? pictures[name] : null;
});
process.stdout.write(JSON.stringify(result));
