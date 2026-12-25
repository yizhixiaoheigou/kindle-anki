// The Kindle at the top of the page: three cards to answer, as the plugin
// shows them. The texts are in the page, in its language.
(function () {
    "use strict";
    var screen = document.getElementById("screen");
    var data = JSON.parse(document.getElementById("cards").textContent);
    var words = data.words, at = 0;

    function el(tag, className, text) {
        var node = document.createElement(tag);
        if (className) node.className = className;
        if (text) node.textContent = text;
        return node;
    }

    function draw(picked, focus) {
        var card = data.cards[at], answered = picked !== undefined;
        screen.textContent = "";
        screen.classList.toggle("answered", answered);
        screen.appendChild(el("div", "bar", words.deck + "　" + (at + 1) + " / " + data.cards.length));
        var done = el("div", "done"), part = el("i");
        part.style.width = (at + 1) / data.cards.length * 100 + "%";
        done.appendChild(part);
        screen.appendChild(done);
        if (answered) {
            var right = picked === card.right, verdict = el("p", "verdict", right ? words.right : words.wrong);
            if (!right) verdict.appendChild(el("small", "", words.should + " " + "ABCD"[card.right]));
            verdict.setAttribute("role", "status");
            screen.appendChild(verdict);
        }
        screen.appendChild(el("p", answered ? "again" : "ask", card.ask));
        var list = el("ul", "options");
        card.options.forEach(function (text, index) {
            var item = el("li"), button = el("button");
            button.type = "button";
            button.appendChild(el("span", "box", "ABCD"[index]));
            button.appendChild(el("span", "", text));
            if (answered) {
                button.disabled = true;
                item.className = index === card.right ? "right" : index === picked ? "wrong" : "other";
                if (index === card.right) button.appendChild(el("em", "", words.isRight));
                else if (index === picked) button.appendChild(el("em", "", words.yours));
            } else {
                button.onclick = function () { draw(index, true); };
            }
            item.appendChild(button);
            list.appendChild(item);
        });
        screen.appendChild(list);
        if (answered) {
            screen.appendChild(el("p", "why", card.why));
            var rate = el("div", "rate"), likely = picked === card.right ? 2 : 0;
            words.ratings.forEach(function (name, index) {
                var button = el("button", index === likely ? "likely" : "", name);
                button.type = "button";
                button.appendChild(el("span", "", words.after[index]));
                button.onclick = function () { at = (at + 1) % data.cards.length; draw(undefined, true); };
                rate.appendChild(button);
            });
            screen.appendChild(rate);
        }
        if (focus) {
            // As e-ink does when it draws a page anew.
            screen.classList.remove("flash");
            void screen.offsetWidth;
            screen.classList.add("flash");
            var next = screen.querySelector(answered ? ".likely" : ".options button");
            if (next) next.focus({ preventScroll: true });
        }
    }

    draw();
}());
