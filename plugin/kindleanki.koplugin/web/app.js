/*
 * Browser import page logic: pick an .apkg, inspect it, convert it locally
 * (KindleAnkiConvert), then push the finished pack onto this Kindle.
 * No keys and no card content ever leave the browser except the finished
 * pack upload to the Kindle itself, and what is typed into the AI and Anki
 * tabs, which goes to the Kindle only.
 *
 * The same page is also the computer converter: a single offline HTML file
 * (packaging/build_standalone_html.py) that only converts and downloads.
 */
(function () {
    "use strict";

    // The words in the page's language (lang.js).
    var T = window.KINDLE_ANKI_TEXT;
    var K = window.KindleApkg;
    var C = window.KindleAnkiConvert;
    // The offline copy, or this page opened from disk, has no Kindle behind it.
    var STANDALONE = window.KINDLE_ANKI_STANDALONE === true || location.protocol === "file:";
    var DOWNLOAD_LABEL = STANDALONE ? T("转换并下载 .zip") : T("下载 .zip");
    var USB_STEPS = T("用 USB 线连上 Kindle，把这个 zip 拷进 Kindle（放哪个文件夹都行），" +
        "再在 Kindle 上打开：工具 → Kindle Anki → 导入卡包 → Kindle 里已有的卡包文件，选中它。");
    var state = {
        fileName: "",
        bytes: null,
        inspect: null,
        fields: [],
        pack: null,
        bundle: null,
        // Set whenever the mapping or title changes, so a stale bundle is
        // never sent after the user edits the fields.
        bundleStale: true,
        busy: false,
        packs: [],
        confirming: null,
    };

    function $(id) { return document.getElementById(id); }
    function esc(value) {
        return String(value == null ? "" : value)
            .replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;")
            .replace(/"/g, "&quot;").replace(/'/g, "&#39;");
    }
    function setError(message) {
        $("error").textContent = message || "";
        if (message) $("error").scrollIntoView({ block: "center" });
    }
    function setNote(id, kind, message) {
        var note = $(id);
        note.className = "note" + (kind ? " " + kind : "");
        // Asked again and again during a sync: the same words are not said twice.
        if (note.textContent !== (message || "")) note.textContent = message || "";
        if (kind === "err") note.scrollIntoView({ block: "nearest" });
    }
    function setStatus(kind, message, help) {
        var status = $("device-info");
        status.setAttribute("data-state", kind);
        if (status.textContent !== message) status.textContent = message;
        $("offline").textContent = help || "";
    }

    // Every call to the Kindle goes through here, so that the header tells
    // whether it answers now, not whether it did when the page was opened.
    function callKindle(path, options) {
        return fetch(path, options).then(function (response) {
            setStatus("ok", T("已连接"));
            return response;
        }, function (err) {
            setStatus("down", T("连不上"), T("连不上 Kindle。看看它是不是休眠了，或导入网页已经关闭；" +
                "在 Kindle 上重新打开，地址和这里一致就能接着用。"));
            throw err;
        });
    }

    function errorText(err) {
        if (err && err.report) return noCardsText(err.report);
        return (err && err.message) || String(err);
    }

    // Anki fields hold HTML. Show what a reader sees, not the markup.
    function plainText(raw) {
        var html = String(raw == null ? "" : raw)
            .replace(/<br\s*\/?>/gi, "\n").replace(/<\/(div|p|li)>/gi, "\n");
        var text;
        if (typeof DOMParser !== "undefined") {
            text = new DOMParser().parseFromString(html, "text/html").body.textContent || "";
        } else {
            text = html.replace(/<[^>]*>/g, " ");
        }
        return text.replace(/[ \t ]+/g, " ").replace(/\s*\n\s*/g, "\n").trim();
    }

    // ------------------------------------------------------------------
    // In-app browsers (WeChat and friends)
    // ------------------------------------------------------------------

    // Scanning the Kindle's QR code with WeChat opens this page in WeChat's
    // own browser, where picking an .apkg from Files is awkward and some
    // builds lack DecompressionStream. Say how to move to the real browser.
    var IN_APP = [
        [/MicroMessenger/i, "微信"],
        [/\bQQ\//, "QQ"],
        [/DingTalk/i, "钉钉"],
        [/AlipayClient/i, "支付宝"],
        [/Weibo/i, "微博"],
        [/Lark|Feishu/i, "飞书"],
    ];

    function showInAppHint() {
        var ua = navigator.userAgent || "";
        var app = null;
        IN_APP.forEach(function (entry) {
            if (!app && entry[0].test(ua)) app = entry[1];
        });
        if (!app) return;
        var ios = /iPhone|iPad|iPod/i.test(ua);
        $("inapp-title").textContent = ios ? T("建议换到 Safari 里打开") : T("建议换到手机浏览器里打开");
        $("inapp-steps").textContent = ios ?
            T("在{0}里选文件可能不方便。点右上角「···」，选「在 Safari 中打开」。", T(app)) :
            T("在{0}里选文件可能不方便。点右上角「···」，选「在浏览器打开」。", T(app));
        $("inapp").hidden = false;
    }

    // ------------------------------------------------------------------
    // Tabs
    // ------------------------------------------------------------------

    var TABS = ["import", "packs", "anki", "ai"];
    function showTab(name) {
        TABS.forEach(function (tab) {
            var selected = tab === name;
            $("tab-" + tab).setAttribute("aria-selected", selected ? "true" : "false");
            $("tab-" + tab).tabIndex = selected ? 0 : -1;
            $("view-" + tab).hidden = !selected;
        });
        setError("");
        setNote("pack-result", "", "");
        // A reload comes back to this tab.
        if (location.hash !== "#" + name && window.history.replaceState) history.replaceState(null, "", "#" + name);
        if (name === "packs") refreshPacks();
        if (name === "anki") openAnki();
        if (name === "ai") $("ai-code-row").hidden = !!acceptedCode;
    }

    // The Kindle's 4 digits, once it took them: the Anki and the AI tab need the
    // same ones, so they are typed once.
    var acceptedCode = null;

    function onTabKey(event) {
        var index = TABS.indexOf(event.target.id.replace("tab-", ""));
        if (index < 0) return;
        var step = event.key === "ArrowRight" ? 1 : event.key === "ArrowLeft" ? -1 : 0;
        if (!step) return;
        var next = TABS[(index + step + TABS.length) % TABS.length];
        showTab(next);
        $("tab-" + next).focus();
        event.preventDefault();
    }

    // ------------------------------------------------------------------
    // Kindle connection and the packs already on it
    // ------------------------------------------------------------------

    // Convert and download only: no tabs, no send button, no Kindle API.
    function initStandalone() {
        setStatus("ok", T("只在本机转换，不上传"));
        $("tabs").hidden = true;
        $("file").accept = ".apkg";
        $("send").hidden = true;
        $("download").className = "btn primary";
        $("download").textContent = DOWNLOAD_LABEL;
        $("step1-hint").textContent = T("选好后，给每种笔记指定正面和背面，再下载 .zip，用 USB 拷进 Kindle。");
    }

    function init() {
        showInAppHint();
        if (STANDALONE) initStandalone();
        TABS.forEach(function (tab) {
            $("tab-" + tab).addEventListener("click", function () { showTab(tab); });
            $("tab-" + tab).addEventListener("keydown", onTabKey);
        });
        if (!STANDALONE) {
            callKindle("/api/info").then(function (response) { return response.json(); }).then(function (info) {
                ai.providers = info.ai_providers || [];
                showProviders(info.ai_configured === true);
            }).catch(function () {});
            refreshPacks();
            document.addEventListener("visibilitychange", function () {
                if (!document.hidden) callKindle("/api/info").catch(function () {});
            });
            // QR codes on the Kindle point at #ai and #anki, also when this
            // page is already open in the tab the phone reuses.
            var followHash = function () {
                if (TABS.indexOf(location.hash.slice(1)) >= 0) showTab(location.hash.slice(1));
            };
            followHash();
            window.addEventListener("hashchange", followHash);
        }
        $("file").addEventListener("change", function (event) {
            var file = event.target.files && event.target.files[0];
            if (file) onFile(file);
            event.target.value = "";  // so that the same file can be chosen again
        });
        var drop = $("drop");
        drop.addEventListener("dragover", function (event) {
            event.preventDefault();
            drop.setAttribute("data-over", "");
        });
        drop.addEventListener("dragleave", function () { drop.removeAttribute("data-over"); });
        drop.addEventListener("drop", function (event) {
            event.preventDefault();
            drop.removeAttribute("data-over");
            var file = event.dataTransfer && event.dataTransfer.files && event.dataTransfer.files[0];
            if (file) onFile(file);
        });
        $("pack-title-input").addEventListener("input", function () {
            markChanged();
        });
        $("models").addEventListener("change", onFieldChange);
        $("models").addEventListener("click", function (event) {
            var head = event.target.closest(".model-head");
            if (!head) return;
            var index = Number(head.dataset.model);
            openModel(state.open === index ? null : index);
        });
        $("send").addEventListener("click", onSend);
        $("download").addEventListener("click", onDownload);
        $("pack-list").addEventListener("click", onPackListClick);
        initAi();
        initAnki();
        if (typeof DecompressionStream === "undefined") {
            setError(T("这个浏览器解不开 .apkg（需要较新的 Chrome、Edge、Safari 或 Firefox）。") +
                (STANDALONE ? T("用新版浏览器打开这个文件再试。") : T("可以换个浏览器，或用电脑版转换器。")));
        }
    }

    function refreshPacks() {
        return callKindle("/api/packs").then(function (response) { return response.json(); }).then(function (data) {
            state.packs = data.packs || [];
            state.confirming = null;
            renderPacks();
        }).catch(function () {});
    }

    function renderPacks() {
        var packs = state.packs;
        $("pack-count").textContent = packs.length ? String(packs.length) : "";
        var list = $("pack-list");
        if (!packs.length) {
            list.innerHTML = "<li class='empty-state'>" + T("Kindle 上还没有卡包。") + "<br>" +
                "<button class='btn quiet' data-action='import'>" + T("导入一个") + "</button></li>";
            return;
        }
        list.innerHTML = packs.map(function (item, index) {
            var confirming = state.confirming === index;
            return "<li><div class='row'>" +
                "<span class='pack'>" + esc(item.title) + "<small>" + T("{0} 张卡片", esc(item.cards)) + "</small></span>" +
                (confirming ? "" :
                    "<button class='btn quiet danger' data-action='ask' data-index='" + index +
                    "' aria-label='" + T("删除 {0}", esc(item.title)) + "'>" + T("删除") + "</button>") +
                "</div>" +
                (confirming ?
                    "<div class='confirm'><p>" + T("学习进度和 AI 对话会一起删除，无法恢复。") + "</p>" +
                    "<div class='buttons'>" +
                    "<button class='btn' data-action='cancel' data-index='" + index + "'>" + T("取消") + "</button>" +
                    "<button class='btn sure' data-action='delete' data-index='" + index + "'>" + T("删除这个卡包") + "</button>" +
                    "</div></div>" : "") +
                "</li>";
        }).join("");
    }

    // Drawing the list anew drops the focus; give it back to where it was.
    function focusPack(action, index) {
        var button = $("pack-list").querySelector("[data-action='" + action + "'][data-index='" + index + "']");
        if (button) button.focus();
    }

    function onPackListClick(event) {
        var button = event.target.closest && event.target.closest("button[data-action]");
        if (!button) return;
        var action = button.getAttribute("data-action");
        var index = Number(button.getAttribute("data-index"));
        if (action === "import") {
            showTab("import");
            $("file").focus();
        } else if (action === "ask") {
            state.confirming = index;
            setNote("pack-result", "", "");
            renderPacks();
            focusPack("cancel", index);
        } else if (action === "cancel") {
            state.confirming = null;
            renderPacks();
            focusPack("ask", index);
        } else if (action === "delete") {
            onDeletePack(state.packs[index], button);
        }
    }

    function onDeletePack(item, button) {
        var fileName = item && item.name;
        if (!fileName) return;
        button.disabled = true;
        button.textContent = T("正在删除…");
        callKindle("/api/packs?name=" + encodeURIComponent(fileName) + "&id=" + encodeURIComponent(item.id || ""), { method: "DELETE" })
            .then(function (response) { return response.json(); })
            .then(function (result) {
                if (result.ok) setNote("pack-result", "ok", T("已删除《{0}》。", item.title));
                else setNote("pack-result", "err", T("没删掉《{0}》：{1}", item.title, result.error || T("Kindle 没有说明原因")));
                return refreshPacks();
            }).catch(function () {
                setNote("pack-result", "err", T("没删掉《{0}》：连不上 Kindle。", item.title));
                state.confirming = null;
                renderPacks();
            }).then(function () { $("pack-result").focus(); });
    }

    // ------------------------------------------------------------------
    // A new version of the plugin, downloaded by hand. The Kindle checks its
    // signature and asks there before it installs anything.
    // ------------------------------------------------------------------

    var UPDATE_NAME = /^(kindleanki\.koplugin|kindle-anki-engine).*\.zip$/i;

    function sendUpdate(file) {
        setError("");
        setBusy(T("正在发送到 Kindle…"));
        setNote("update-result", "info", T("正在发送到 Kindle…"));
        callKindle("/api/update", {
            method: "POST",
            headers: { "Content-Type": "application/zip" },
            body: file,
        }).then(function (response) { return response.json(); }).then(function (result) {
            setBusy("");
            if (result.ok) setNote("update-result", "ok", T("更新包已送到。请在 Kindle 屏幕上点「安装」。"));
            else setNote("update-result", "err", T("Kindle 没收下这个更新包：{0}", result.error || T("没有说明原因")));
        }).catch(function (err) {
            setBusy("");
            setNote("update-result", "err", errorText(err));
        });
    }

    // ------------------------------------------------------------------
    // Step 1: the .apkg file
    // ------------------------------------------------------------------

    // What to do with a file shows once there is one that can be read.
    function showSteps(shown) {
        $("step1-hint").hidden = shown;
        $("step2").hidden = $("step3").hidden = !shown;
    }

    // The bundle made before no longer fits what is chosen on the page.
    function markChanged() {
        state.bundleStale = true;
        state.changes = (state.changes || 0) + 1;
    }

    function onFile(file) {
        if (state.busy) {
            setError(T("正在转换，等它完成再换文件。"));
            return;
        }
        setNote("update-result", "", "");
        if (!STANDALONE && UPDATE_NAME.test(file.name)) {
            sendUpdate(file);
            return;
        }
        if (typeof K === "undefined" || typeof C === "undefined") {
            setError(T("页面脚本没有加载完整（apkg.js 或 convert.js）。刷新本页再试。"));
            return;
        }
        if (!/\.apkg$/i.test(file.name)) {
            setError(T("这不是 .apkg 文件。在 Anki 里用「导出」生成 .apkg。"));
            return;
        }
        setError("");
        setNote("report", "", "");
        state.pack = null;
        state.bundle = null;
        markChanged();
        // A larger file chosen before may be read later than this one.
        var turn = state.changes;
        function outdated() { return state.file !== turn; }
        state.file = turn;
        state.bytes = null;
        // Forget the previous file now, so a failed read cannot leave its
        // note types behind for the convert button.
        state.inspect = null;
        state.fields = [];
        $("pack-title-input").value = "";
        showSteps(false);
        $("drop").setAttribute("data-picked", "");
        $("drop-title").textContent = file.name;
        $("file-name").textContent = T("正在读取…");
        var reader = new FileReader();
        reader.onload = function () {
            if (outdated()) return;
            state.bytes = new Uint8Array(reader.result);
            state.fileName = file.name;
            C.inspectApkg(state.bytes, file.name).then(function (info) {
                if (outdated()) return;
                state.inspect = info;
                $("file-name").textContent = T("换一个");
                renderModels(info);
                showSteps(true);
            }).catch(function (err) {
                if (outdated()) return;
                $("file-name").textContent = T("换一个");
                setError(T("读不了《{0}》，可能没下载完整，或不是 Anki 导出的。" +
                    "在 Anki 里重新导出一次，勾上「支持旧版本 Anki」再试。\n详情：{1}", file.name, errorText(err)));
            });
        };
        reader.onerror = function () {
            if (outdated()) return;
            $("file-name").textContent = T("换一个");
            setError(T("浏览器读不了所选文件。"));
        };
        reader.readAsArrayBuffer(file);
    }

    // ------------------------------------------------------------------
    // Step 2: field mapping and the Kindle preview
    // ------------------------------------------------------------------

    // Mirrors the desktop converter: under every field show a muted
    // "例如 …" snippet of that field's own content from the first real note,
    // so cryptic field names are identifiable at a glance.
    function fieldSample(sample, fieldIndex) {
        var text = plainText(sample && sample[fieldIndex]).replace(/\s+/g, " ");
        if (!text) return "";
        if (text.length > 40) text = text.slice(0, 40).replace(/\s+$/, "") + "…";
        return esc(text);
    }

    function fieldRows(model, index) {
        return model.fields.map(function (name, fieldIndex) {
            var sample = fieldSample(model.sample, fieldIndex);
            var label = esc(name || T("字段{0}", fieldIndex + 1));
            function chip(side, text) {
                return "<label class='chip'><input type='checkbox' data-model='" + index +
                    "' data-side='" + side + "' value='" + fieldIndex +
                    "' aria-label='" + T("{0} 放{1}", label, text) + "'><span>" + text + "</span></label>";
            }
            return "<li><span class='field-text'><span>" + label + "</span>" +
                (sample ? "<span class='field-sample'>" + T("例如 {0}", sample) + "</span>" : "") + "</span>" +
                "<span class='sides'>" + chip("front", T("正面")) + chip("back", T("背面")) + "</span></li>";
        }).join("");
    }

    function renderModels(info) {
        $("pack-title-input").placeholder = info.suggested_title || info.title || T("留空就用文件名");
        state.fields = info.models.map(function () { return { front: [], back: [] }; });
        var host = $("models");
        if (!info.models.length) {
            host.innerHTML = "<p class='note err'>" + T("这个文件里没有能识别的笔记类型。") + "</p>";
            return;
        }
        host.innerHTML = info.models.map(function (model, index) {
            return "<div class='model' id='model-" + index + "'>" +
                "<button class='model-head' data-model='" + index + "' aria-controls='body-" + index + "'>" +
                "<strong>" + esc(model.name) + "</strong>" +
                "<span class='need' id='need-" + index + "'></span></button>" +
                "<div class='model-body' id='body-" + index + "'>" +
                "<ul class='fields'>" + fieldRows(model, index) + "</ul>" +
                "<div class='screen' id='screen-" + index + "' aria-hidden='true'></div>" +
                "</div></div>";
        }).join("");
        openModel(0);
        renderPreviews();
    }

    // One note type at a time, so that the page stays short.
    function openModel(index) {
        state.open = index;
        state.inspect.models.forEach(function (_model, each) {
            $("body-" + each).hidden = each !== index;
            document.querySelector("#model-" + each + " .model-head")
                .setAttribute("aria-expanded", each === index ? "true" : "false");
        });
    }

    // render turns a raw field into what the card shows; the default is
    // the field as it is.
    function sideText(model, list, render) {
        return list.map(function (fieldIndex) {
            var raw = String((model.sample && model.sample[fieldIndex]) || "");
            if (render) raw = render(raw);
            raw = C.formulasToHtml(raw);
            // The converter keeps an image-only field, so show that it is there.
            return plainText(raw) || (/<\s*img\b/i.test(raw) ? T("（图片）") : "");
        }).filter(Boolean).join("\n");
    }

    // A cloze note previews as its first card: the lowest cloze number in the
    // note hidden on the front and revealed on the back, above Back Extra.
    function clozeSides(model, fields) {
        var numbers = fields.front.map(function (fieldIndex) {
            return String((model.sample && model.sample[fieldIndex]) || "");
        }).join("").match(/\{\{c\d+::/g) || [];
        var number = numbers.length ? Math.min.apply(null, numbers.map(function (found) {
            return parseInt(found.slice(3), 10);
        })) : 1;
        function hide(raw) { return C.renderCloze(raw, number, false)[0]; }
        function reveal(raw) { return C.renderCloze(raw, number, true)[0]; }
        if (sideText(model, fields.front, reveal).indexOf("[image-occlusion:") >= 0) {
            return { front: T("Anki 的图片遮挡卡暂不支持，转换时会跳过。"), back: "—" };
        }
        return {
            front: sideText(model, fields.front, hide),
            back: [sideText(model, fields.front, reveal), sideText(model, fields.back)]
                .filter(Boolean).join("\n"),
        };
    }

    function renderPreviews() {
        if (!state.inspect) return;
        state.inspect.models.forEach(function (model, index) {
            var fields = state.fields[index];
            var cloze = model.kind === "cloze";
            var complete = fieldsComplete(model, fields);
            $("model-" + index).setAttribute("data-incomplete", complete ? "false" : "true");
            if (complete) $("model-" + index).removeAttribute("data-flagged");
            function names(list) {
                return list.map(function (field) { return model.fields[field] || T("字段{0}", field + 1); }).join(T("、"));
            }
            $("need-" + index).textContent = complete ? names(fields.front) + " / " + names(fields.back) :
                !fields.front.length && !fields.back.length ? T("还没选字段") :
                !fields.front.length ? T("还差正面字段") : T("还差背面字段");
            var sides = cloze ? clozeSides(model, fields)
                : { front: sideText(model, fields.front), back: sideText(model, fields.back) };
            var front = sides.front;
            var back = sides.back;
            var hasBack = fields.back.length > 0;
            var emptyField = T("（这个字段在第一条笔记里是空的）");
            $("screen-" + index).innerHTML =
                (fields.front.length ? "<div class='front'>" + esc(front || emptyField) + "</div>"
                    : "<div class='front empty'>" + T("问题会显示在这里") + "</div>") +
                (hasBack ? "<div class='back'>" + esc(back || emptyField) + "</div>"
                    : "<div class='back empty'>" + T("答案会显示在这里") + "</div>");
        });
    }

    function onFieldChange(event) {
        var input = event.target;
        if (!input || !input.dataset || input.dataset.model == null) return;
        var index = Number(input.dataset.model);
        var side = input.dataset.side;
        var value = Number(input.value);
        var list = state.fields[index] && state.fields[index][side];
        if (!list) return;
        var position = list.indexOf(value);
        if (input.checked && position < 0) list.push(value);
        if (!input.checked && position >= 0) list.splice(position, 1);
        list.sort(function (a, b) { return a - b; });
        markChanged();
        setNote("report", "", "");
        renderPreviews();
    }

    function currentMapping() {
        var mapping = {};
        if (!state.inspect) return mapping;
        state.inspect.models.forEach(function (model, index) {
            mapping[String(model.id)] = {
                front: state.fields[index].front.slice(),
                back: state.fields[index].back.slice(),
            };
        });
        return mapping;
    }

    // Every note type needs a back field, cloze too: there it is Back Extra,
    // which would otherwise be dropped without anyone noticing.
    function fieldsComplete(model, fields) {
        return !!fields && fields.front.length > 0 && fields.back.length > 0;
    }

    function incompleteModel() {
        if (!state.inspect) return null;
        for (var index = 0; index < state.inspect.models.length; index++) {
            var fields = state.fields[index] || {};
            if (!fieldsComplete(state.inspect.models[index], fields)) {
                return { name: state.inspect.models[index].name, index: index };
            }
        }
        return null;
    }

    // ------------------------------------------------------------------
    // Step 3: convert, then send or download
    // ------------------------------------------------------------------

    function skipSummary(reasons) {
        var names = {
            unsupported_model: "笔记类型不支持",
            non_primary_template: "非主模板",
            missing_deck: "缺少牌组",
            empty_front: "正面为空",
            empty_back: "背面为空",
            not_enough_options: "选项不足",
            unreadable_correct_answer: "无法识别答案",
            image_occlusion: "图片遮挡卡",
            cloze_not_found: "填空编号对不上",
        };
        return Object.keys(reasons).map(function (key) {
            return T(names[key] || key) + " " + reasons[key];
        }).join(T("，"));
    }

    // What to change, for the reason that skipped the most cards. Keep in
    // step with SKIP_HINTS in tools/kindle_import_ui.py.
    var SKIP_HINTS = {
        unsupported_model: "认不出笔记类型。给它勾上正面和背面字段再转。",
        non_primary_template: "每条笔记只导入第一张卡，反向卡会跳过。",
        missing_deck: "导出文件里找不到卡片所在的牌组。在 Anki 里重新导出整个牌组。",
        empty_front: "勾选的正面字段既没有文字也没有图片。换一个正面字段再转。",
        empty_back: "勾选的背面字段既没有文字也没有图片（只有音频也算空）。给背面换一个有内容的字段。",
        not_enough_options: "选择题读不出两个以上选项。检查选项字段。",
        unreadable_correct_answer: "选择题的答案读不出来。检查答案字段。",
        image_occlusion: "Anki 的图片遮挡卡暂不支持。",
        cloze_not_found: "这些卡的填空编号在正面字段里找不到，可能是填空写法有误或 Anki 留下的空卡。在 Anki 里用「工具 → 检查空卡片」清理后重新导出。",
    };

    function noCardsText(report) {
        if (!report.total_cards) return T("这个 .apkg 里没有卡片。在 Anki 里选中有卡片的牌组再导出。");
        var reasons = report.skipped_reasons || {};
        var top = null;
        Object.keys(reasons).forEach(function (key) {
            if (top === null || reasons[key] > reasons[top]) top = key;
        });
        return T("没有可导入的卡片：{0} 张全部跳过（{1}）。", report.total_cards || 0, skipSummary(reasons)) +
            (top && SKIP_HINTS[top] ? T(SKIP_HINTS[top]) : "");
    }

    function setBusy(label) {
        state.busy = !!label;
        $("send").disabled = state.busy;
        $("download").disabled = state.busy;
        if (STANDALONE) $("download").textContent = label || DOWNLOAD_LABEL;
        else $("send").textContent = label || T("发送到 Kindle");
    }

    // Resolves to the bundle for the current mapping, converting only when
    // the mapping or title changed since the last conversion.
    function convert() {
        if (!state.bytes || !state.inspect) {
            return Promise.reject(new Error(T("先选一个能读取的 .apkg 文件。")));
        }
        var missing = incompleteModel();
        if (missing) {
            state.fields.forEach(function (fields, index) {
                if (!fieldsComplete(state.inspect.models[index], fields)) {
                    $("model-" + index).setAttribute("data-flagged", "");
                }
            });
            openModel(missing.index);
            $("model-" + missing.index).scrollIntoView({ block: "center" });
            return Promise.reject(new Error(T("「{0}」还没选好：正面和背面字段每项至少一个。", missing.name)));
        }
        if (state.bundle && !state.bundleStale) return Promise.resolve(state.bundle);
        var title = $("pack-title-input").value.trim();
        // All of it from one file and one choice, whatever is changed meanwhile.
        var bytes = state.bytes, fileName = state.fileName, changes = state.changes, made;
        return C.importApkg(bytes, fileName, {
            ai: {},
            fieldMapping: currentMapping(),
            title: title || null,
        }).then(function (pack) {
            made = pack;
            return C.writeKindleBundle(pack, C.openArchive(bytes, fileName), { fileName: fileName });
        }).then(function (bundle) {
            state.pack = made;
            state.bundle = bundle;
            state.bundleStale = state.changes !== changes;
            return bundle;
        });
    }

    function conversionSummary() {
        var report = state.pack.report;
        return T("{0} 张卡片，{1} 个牌组", report.imported_cards, state.pack.decks.length) +
            (report.media_files ? T("，图片 {0} 张", report.media_files) : "") +
            (report.skipped_cards ? T("。跳过 {0} 张（{1}）", report.skipped_cards,
                skipSummary(report.skipped_reasons)) : "");
    }

    function sendBundle(bundle, replace) {
        setBusy(T("正在发送到 Kindle…"));
        return callKindle("/api/packs?name=" + encodeURIComponent(bundle.stem) + (replace ? "&replace=1" : ""), {
            method: "POST",
            headers: { "Content-Type": "application/zip" },
            body: bundle.zipBytes,
        }).then(function (response) { return response.json(); }).then(function (result) {
            if (!result.ok || !result.confirm) return result;
            setBusy("");
            if (window.confirm(T("新文件里少了 {0} 张 Kindle 上已有的卡。\n仍然更新吗？" +
                "少的这些卡和进度会被移除，另外 {1} 张保留进度。", result.removed, result.kept))) {
                return sendBundle(bundle, true);
            }
            return { cancelled: true };
        });
    }

    function onSend() {
        if (state.busy) return;
        setError("");
        setNote("report", "", "");
        setBusy(T("正在转换…"));
        convert().then(function (bundle) {
            return sendBundle(bundle, false);
        }).then(function (result) {
            setBusy("");
            if (result.cancelled) {
                setNote("report", "info", T("没有更新，Kindle 上还是原来的卡包。"));
            } else if (result.ok && result.existing) {
                setNote("report", "info", T("Kindle 上已经有另一个也叫《{0}》的卡包，这次没有发送。\n" +
                    "请给这个卡包换个标题，或先在「卡包」里删除那一个。", result.title));
            } else if (result.ok && result.kept) {
                setNote("report", "ok", T("已更新 Kindle 上的《{0}》：{1} 张卡保留了进度，新增 {2} 张",
                    result.title, result.kept, result.added) +
                    (result.removed ? T("，移除 {0} 张", result.removed) : "") + T("。"));
            } else if (result.ok) {
                setNote("report", state.pack.report.skipped_cards ? "info" : "ok",
                    T("已发送到 Kindle：《{0}》，{1}。\n在 Kindle 上打开「我的卡包」就能开始学。", result.title, conversionSummary()));
            } else {
                setNote("report", "err", T("Kindle 没收下这个卡包：{0}", result.error || T("没有说明原因")));
            }
            refreshPacks();
        }).catch(function (err) {
            setBusy("");
            setNote("report", "err", errorText(err));
        });
    }

    function onDownload() {
        if (state.busy || typeof Blob === "undefined") return;
        setError("");
        setBusy(T("正在转换…"));
        convert().then(function (bundle) {
            setBusy("");
            var blob = new Blob([bundle.zipBytes], { type: "application/zip" });
            var link = document.createElement("a");
            link.href = URL.createObjectURL(blob);
            link.download = bundle.zipName;
            document.body.appendChild(link);
            link.click();
            document.body.removeChild(link);
            setTimeout(function () { URL.revokeObjectURL(link.href); }, 5000);
            setNote("report", "ok", T("已下载 {0}：{1}。", bundle.zipName, conversionSummary()) +
                (STANDALONE ? "\n" + USB_STEPS : ""));
        }).catch(function (err) {
            setBusy("");
            setNote("report", "err", errorText(err));
        });
    }

    // ------------------------------------------------------------------
    // AI settings
    // ------------------------------------------------------------------

    // Remembers a code the Kindle took, and forgets one it refuses. One that was
    // good before is no typing error: the page was opened anew on the Kindle.
    function takeCode(response, code, answer) {
        var refused = response.status === 403 || response.status === 429;
        if (refused && acceptedCode === code) {
            answer.error = T("Kindle 上重新打开过这个网页，配对码变了。请填屏幕上的新配对码。");
        }
        acceptedCode = refused ? null : code;
        if (refused) anki.code = anki.data = null;
        $("ai-code-row").hidden = !refused;
        return answer;
    }

    // `providers` are the services the Kindle knows (aiproviders.lua), `models`
    // what the chosen one offers for this key. The Kindle asks for them: the
    // services do not answer a page from elsewhere.
    var ai = { providers: [], models: [], turn: 0 };

    function initAi() {
        $("ai-save").addEventListener("click", onSaveAiSettings);
        $("ai-get-models").addEventListener("click", onGetModels);
        $("ai-provider").addEventListener("change", function () {
            $("ai-endpoint").value = $("ai-model").value = "";
            onServiceChanged();
        });
        ["ai-endpoint", "ai-key"].forEach(function (id) { $(id).addEventListener("input", onServiceChanged); });
        $("ai-model").addEventListener("input", function () { showModels(true); });
        $("ai-model").addEventListener("focus", function () { showModels(true); });
        $("ai-models").addEventListener("click", function (event) {
            var button = event.target.closest("button");
            if (!button) return;
            $("ai-model").value = button.textContent;
            showModels(false);
            $("ai-save").focus();
        });
    }

    function showProviders(configured) {
        var select = $("ai-provider"), before = select.value;
        select.textContent = "";
        if (configured) select.add(new Option(T("保持不变"), ""));
        ai.providers.forEach(function (provider) { select.add(new Option(provider.name, provider.id)); });
        if (before && !configured) select.value = before;
        $("ai-prompt").placeholder = configured ? T("保持不变") : T("可不填");
        $("ai-state").textContent = configured ? T("这台 Kindle 已经设置过 AI。只改要改的，其他不用动。") :
            T("选服务商，填它的密钥和配对码，再选一个模型。");
        onServiceChanged();
    }

    function chosenProvider() {
        return ai.providers.filter(function (provider) { return provider.id === $("ai-provider").value; })[0] || null;
    }

    // Another service or key has other models.
    function onServiceChanged() {
        var provider = chosenProvider();
        $("ai-endpoint-row").hidden = !provider || !!provider.endpoint;
        $("ai-key").placeholder = provider ? "sk-…" : T("保持不变");
        $("ai-model").placeholder = provider ? T("获取后选，或自己填") : T("保持不变");
        ai.models = [];
        ai.turn += 1;
        showModels(false);
    }

    // The models whose name has what is typed; all of them for a complete name.
    function showModels(open) {
        var typed = $("ai-model").value.trim().toLowerCase();
        var whole = ai.models.some(function (model) { return model.toLowerCase() === typed; });
        var list = $("ai-models");
        list.textContent = "";
        if (open) ai.models.forEach(function (model) {
            if (!whole && model.toLowerCase().indexOf(typed) < 0) return;
            var button = document.createElement("button");
            button.type = "button";
            button.className = "model-name";
            button.textContent = model;
            list.appendChild(button);
        });
        list.hidden = !list.firstChild;
    }

    // What is filled in, for the Kindle; null after saying what is missing.
    function aiFields() {
        var provider = chosenProvider();
        var fields = {
            endpoint: provider ? provider.endpoint || $("ai-endpoint").value.trim() : "",
            format: provider ? provider.format : undefined,
            model: $("ai-model").value.trim(),
            api_key: $("ai-key").value.trim(),
            system_prompt: $("ai-prompt").value.trim(),
        };
        if (provider && !fields.endpoint) {
            setNote("ai-result", "err", T("填服务商的接口地址。"));
            $("ai-endpoint").focus();
            return null;
        }
        return fields;
    }

    function sendAi(path, fields, button, busyText) {
        var code = acceptedCode || $("ai-code").value.trim();
        if (!/^\d{4}$/.test(code)) {
            setNote("ai-result", "err", T("填 Kindle 弹窗里显示的 4 位配对码。"));
            $("ai-code").focus();
            return Promise.resolve(null);
        }
        var label = button.textContent;
        setNote("ai-result", "", "");
        button.disabled = true;
        button.textContent = busyText;
        return callKindle(path, {
            method: "POST",
            headers: { "Content-Type": "application/json", "X-Pairing-Code": code },
            body: JSON.stringify(fields),
        }).then(function (response) {
            return response.json().then(function (answer) { return takeCode(response, code, answer); });
        }).catch(function () {
            return { ok: false, error: T("连不上 Kindle。") };
        }).then(function (answer) {
            button.disabled = false;
            button.textContent = label;
            return answer;
        });
    }

    function onGetModels() {
        var fields = aiFields();
        if (!fields) return;
        if (chosenProvider() && !fields.api_key) {
            setNote("ai-result", "err", T("先填 API 密钥。"));
            $("ai-key").focus();
            return;
        }
        var turn = ai.turn;
        sendAi("/api/ai-models", fields, $("ai-get-models"), T("正在获取…")).then(function (answer) {
            if (!answer || turn !== ai.turn) return;
            if (!answer.ok) {
                setNote("ai-result", "err", answer.error || T("Kindle 没有说明原因"));
                return;
            }
            ai.models = answer.models || [];
            $("ai-model").value = "";
            showModels(true);
            setNote("ai-result", "ok", T("取到 {0} 个模型。点一个，或在「模型」里输入几个字来找。", ai.models.length));
        });
    }

    function onSaveAiSettings() {
        var fields = aiFields();
        if (!fields) return;
        if (!fields.endpoint && !fields.model && !fields.api_key && !fields.system_prompt) {
            setNote("ai-result", "err", T("还没有改任何内容。"));
            return;
        }
        if (chosenProvider() && !fields.model) {
            setNote("ai-result", "err", T("先选一个模型，或者自己填模型名称。"));
            $("ai-model").focus();
            return;
        }
        sendAi("/api/ai-settings", fields, $("ai-save"), T("正在保存…")).then(function (answer) {
            if (!answer) return;
            if (!answer.ok) {
                setNote("ai-result", "err", T("没保存：{0}", answer.error || T("Kindle 没有说明原因")));
                return;
            }
            var provider = chosenProvider();
            var summary = T("已保存到 Kindle。");
            if (provider) summary += T("\n服务商：{0}", provider.endpoint ? provider.name : answer.endpoint);
            if (answer.model) summary += T("\n模型：{0}", answer.model);
            if (answer.key_masked) summary += T("\n密钥：{0}", answer.key_masked);
            $("ai-key").value = $("ai-endpoint").value = $("ai-model").value = $("ai-prompt").value = "";
            $("ai-provider").value = "";
            showProviders(true);
            setNote("ai-result", "ok", summary);
        });
    }

    // ------------------------------------------------------------------
    // Anki sync: orders for the Kindle, and how they go (ankipage.lua)
    // ------------------------------------------------------------------

    var POLL_MS = 1500;
    // `code` once the Kindle took it, `view` what the owner is looking at:
    // null for what the state calls for, or "login" / "decks".
    // `job` is the order this page waits for.
    var anki = { code: null, data: null, view: null, job: null, waiting: false, failures: 0 };

    // Calls back with the Kindle's answer. Rejects when there is none.
    function askKindle(order) {
        var code = anki.code;
        return callKindle("/api/anki", {
            method: "POST",
            headers: { "Content-Type": "application/json", "X-Pairing-Code": code },
            body: JSON.stringify(order),
        }).then(function (response) {
            return response.json().then(function (answer) { return takeCode(response, code, answer); });
        });
    }

    function sendOrder(order, words) {
        if (anki.waiting) return Promise.resolve(false);
        anki.waiting = true;
        setNote("anki-result", "info", words || T("正在问 Kindle…"));
        renderAnki();
        return askKindle(order).then(function (answer) {
            anki.waiting = false;
            if (!answer.ok) {
                setNote("anki-result", "err", answer.error || T("Kindle 没有说明原因"));
                renderAnki();
                return false;
            }
            setNote("anki-result", "", "");
            takeState(answer);
            return true;
        }).catch(function () {
            anki.waiting = false;
            setNote("anki-result", "err", T("没办成：连不上 Kindle。"));
            renderAnki();
            return false;
        });
    }

    function takeState(data) {
        var job = data.job;
        anki.data = data;
        if (job && job.running) {
            anki.job = job.id;
            setNote("anki-result", "info", T("{0}\n做完之前 Kindle 不会自动休眠。要停下，点一下 Kindle 的屏幕。", job.text || T("Kindle 正在处理…")));
            setTimeout(pollAnki, POLL_MS);
        } else if (job && anki.job === job.id) {
            anki.job = null;
            setNote("anki-result", job.ok ? "ok" : "err", job.text);
            if (job.ok) anki.view = job.kind === "sync" ? null : "decks";
            if (anki.view === "decks") renderDecks();
            // Kept for another try only when it was not the password's fault.
            if (job.ok || job.error === "login_failed") $("anki-password").value = "";
            if (job.ok || job.error === "wrong_code" || job.error === "pairing_closed") $("anki-pair-code").value = "";
            // The key is refused after the password was changed.
            if (["login_failed", "login_needed", "not_paired"].indexOf(job.error) >= 0) openLogin();
        } else if (anki.job === "kindle") {
            // Begun on the Kindle; its own screen says how it went.
            anki.job = null;
            setNote("anki-result", "info", T("Kindle 上的同步结束了，结果看 Kindle 屏幕。"));
        }
        renderAnki();
    }

    // Only while the Kindle works on an order: asking keeps it awake.
    function pollAnki() {
        askKindle({ action: "state" }).then(function (answer) {
            anki.failures = 0;
            if (answer.ok) return takeState(answer);
            anki.job = null;
            setNote("anki-result", "err", answer.error);
            renderAnki();
        }).catch(function () {
            anki.failures += 1;
            // The Kindle answers nobody for a while when it starts something.
            if (anki.failures < 20) return setTimeout(pollAnki, POLL_MS);
            anki.failures = 0;
            anki.job = null;
            anki.data = null;
            anki.code = null;
            setNote("anki-result", "err", T("Kindle 没有回应。看看 Kindle 屏幕上怎么说，再填配对码回到这里。"));
            renderAnki();
        });
    }

    function deckName(name) { return String(name || "").replace(/::/g, " › "); }

    function stateRow(left, right) {
        return "<li class='row'><span>" + esc(left) + "</span><span>" + esc(right) + "</span></li>";
    }

    function renderAnki() {
        var data = anki.data;
        var running = !!(data && data.job && data.job.running);
        var busy = running || anki.waiting;
        var paired = !!(data && data.paired);
        var view = !data ? "gate" : running ? null : !paired ? "login" : anki.view || "home";
        if (view === "decks" && !(data.decks && data.decks.length)) view = "home";
        ["gate", "home", "login", "decks"].forEach(function (name) { $("anki-" + name).hidden = name !== view; });
        ["open", "sync", "choose", "again", "leave", "fetch", "pair", "log-in", "back", "decks-back"].forEach(function (name) {
            $("anki-" + name).disabled = busy;
        });
        $("anki-back").hidden = !paired;
        var percent = running ? data.job.percent : null;
        $("anki-hint").hidden = view !== "home" && view !== "gate";
        $("anki-progress").hidden = typeof percent !== "number";
        if (typeof percent === "number") $("anki-progress").value = percent;
        if (view === "home") {
            $("anki-state").innerHTML =
                stateRow(T("连接到"), data.way === "anki" ? T("Anki（{0}）", data.host) :
                    (data.way === "server" ? data.host : "AnkiWeb") + " · " + data.user) +
                stateRow(T("上次同步"), data.synced || T("还没有同步过")) +
                stateRow(T("没送出的刷题记录"), data.pending ? T("{0} 条", data.pending) : data.unsent ? T("有，下次同步送出") : T("没有")) +
                (data.here || []).map(function (deck) {
                    return stateRow(deckName(deck.name), data.unfinished && deck.cards < deck.total ?
                        T("{0} / {1} 张，可学 {2}", deck.cards, deck.total, deck.today) :
                        T("{0} 张，可学 {1}", deck.cards, deck.today));
                }).join("") +
                (data.unfinished ? stateRow(T("卡片和图片"), T("还没取完，点「立即同步」接着取")) : "");
        }
        if (view === "login") renderLogin();
    }

    function renderDecks() {
        $("anki-deck-list").innerHTML = (anki.data.decks || []).map(function (deck) {
            return "<li><label class='check'><input type='checkbox' value='" + esc(deck.id) + "'" +
                (deck.chosen ? " checked" : "") + "><span class='deck'>" + esc(deckName(deck.name)) +
                "</span><span class='total'>" + T("{0} 张", esc(deck.total)) + "</span></label></li>";
        }).join("");
    }

    function renderLogin() {
        var own = $("anki-where-own").checked, mine = $("anki-where-mine").checked;
        $("anki-pair-form").hidden = !mine;
        $("anki-login-form").hidden = mine;
        $("anki-pair-code").placeholder = anki.data.way === "anki" ? T("只是地址变了就不填") : T("6 位数");
        $("anki-no-engine").hidden = anki.data.engine;
        $("anki-risk").hidden = own;
        $("anki-server-row").hidden = !own;
        $("anki-user-label").textContent = own ? T("用户名") : T("邮箱");
    }

    function openAnki() {
        renderAnki();
        if (anki.data) return lookAgain();
        // Accepted on the AI tab already.
        if (acceptedCode && !anki.waiting) {
            anki.code = acceptedCode;
            sendOrder({ action: "state" });
        } else if (!anki.waiting) $("anki-code").focus();
    }

    // Back on this tab: a sync may have been begun or ended on the Kindle.
    function lookAgain() {
        if (!anki.code || !anki.data || anki.job || anki.waiting || $("view-anki").hidden) return;
        askKindle({ action: "state" }).then(function (answer) {
            if (anki.job || anki.waiting) return;
            if (answer.ok) return takeState(answer);
            setNote("anki-result", "err", answer.error);
            renderAnki();
        }).catch(function () {});
    }

    function onAnkiCode() {
        var code = $("anki-code").value.trim();
        if (!/^\d{4}$/.test(code)) {
            setNote("anki-result", "err", T("填 Kindle 弹窗里显示的 4 位配对码。"));
            $("anki-code").focus();
            return;
        }
        anki.code = code;
        anki.view = null;
        sendOrder({ action: "state" }).then(function (ok) {
            if (!ok) return;
            $("anki-code").value = "";
        });
    }

    // The form as the Kindle is connected now, to change it.
    function openLogin() {
        var way = anki.data.way;
        anki.view = "login";
        $(way === "server" ? "anki-where-own" : way === "ankiweb" ? "anki-where-web" : "anki-where-mine").checked = true;
        if (way === "anki") $("anki-host").value = anki.data.host || "";
        if (way === "server") $("anki-server").value = anki.data.host || "";
        if (anki.data.user) $("anki-user").value = anki.data.user;
    }

    function onPair() {
        var order = { action: "pair", host: $("anki-host").value.trim(), code: $("anki-pair-code").value.trim() };
        var missing = !order.host ? T("请填写 Anki 里显示的地址。") :
            !order.code && anki.data.way !== "anki" ? T("请填写 Anki 里显示的配对码。") : "";
        if (missing) {
            setNote("anki-result", "err", missing);
            return;
        }
        anki.view = "login";
        sendOrder(order, T("正在连接…"));
    }

    function onLogIn() {
        var own = $("anki-where-own").checked;
        var order = {
            action: "login",
            own_server: own,
            server: own ? $("anki-server").value.trim() : "",
            user: $("anki-user").value.trim(),
            password: $("anki-password").value,
            accept_risk: !own && $("anki-accept").checked,
        };
        var missing = own && !order.server ? T("请填写同步服务器的地址。") :
            !order.user || !order.password ? T("请填写账号和密码。") :
            !own && !order.accept_risk ? T("请先看完上面的提示，并勾选接受风险。") : "";
        if (missing) {
            setNote("anki-result", "err", missing);
            return;
        }
        anki.view = "login";
        sendOrder(order, T("正在把登录信息交给 Kindle…"));
    }

    function onChooseDecks() {
        sendOrder({ action: "decks" }, T("正在读取牌组…"));
    }

    function onFetchDecks() {
        var ids = [];
        $("anki-deck-list").querySelectorAll("input:checked").forEach(function (box) { ids.push(box.value); });
        if (!ids.length) {
            setNote("anki-result", "err", T("至少选一个牌组。"));
            return;
        }
        sendOrder({ action: "sync", decks: ids, account: anki.data.account }, T("正在交给 Kindle…"));
    }

    function onSyncNow() {
        if (!anki.data.here && !(anki.data.decks || []).some(function (deck) { return deck.chosen; })) {
            onChooseDecks();
            return;
        }
        sendOrder({ action: "sync" }, T("正在交给 Kindle…"));
    }

    // This page may have been open since yesterday: ask how things stand first.
    // The Kindle refuses if they change while the question is on screen.
    function onLeaveAnki() {
        sendOrder({ action: "state" }).then(function (ok) {
            if (ok && anki.data.paired && !anki.job) confirmLeaving();
        });
    }

    function confirmLeaving() {
        var lost = anki.data.pending ? T("还有 {0} 条刷题记录没有交给 Anki，断开后会丢失。\n\n", anki.data.pending) :
            anki.data.unsent ? T("上次同步的刷题记录还没送到同步服务器，断开后会丢失。\n\n") : "";
        if (!window.confirm(lost + T("断开后，Kindle 会忘掉这个账号，并移除同步来的牌组。Anki 里的卡片不受影响。\n确定断开吗？"))) return;
        anki.view = null;
        sendOrder({
            action: "disconnect", account: anki.data.account, pending: anki.data.pending, unsent: anki.data.unsent,
        }, T("正在断开…")).then(function (ok) {
            if (ok) setNote("anki-result", "ok", T("已断开。"));
            else lookAgain();
        });
    }

    function initAnki() {
        function onEnter(id, action) {
            $(id).addEventListener("keydown", function (event) { if (event.key === "Enter") action(); });
        }
        function look(view) {
            anki.view = view;
            setNote("anki-result", "", "");
            renderAnki();
        }
        $("anki-open").addEventListener("click", onAnkiCode);
        document.addEventListener("visibilitychange", function () { if (!document.hidden) lookAgain(); });
        onEnter("anki-code", onAnkiCode);
        $("anki-log-in").addEventListener("click", onLogIn);
        onEnter("anki-password", onLogIn);
        $("anki-pair").addEventListener("click", onPair);
        onEnter("anki-pair-code", onPair);
        ["mine", "web", "own"].forEach(function (where) {
            $("anki-where-" + where).addEventListener("change", function () {
                // Typed for one place, it must not go to another.
                $("anki-password").value = "";
                renderLogin();
            });
        });
        $("anki-sync").addEventListener("click", onSyncNow);
        $("anki-choose").addEventListener("click", onChooseDecks);
        $("anki-fetch").addEventListener("click", onFetchDecks);
        $("anki-again").addEventListener("click", function () {
            openLogin();
            look("login");
        });
        $("anki-back").addEventListener("click", function () { look(null); });
        $("anki-decks-back").addEventListener("click", function () { look(null); });
        $("anki-leave").addEventListener("click", onLeaveAnki);
    }

    init();
})();
