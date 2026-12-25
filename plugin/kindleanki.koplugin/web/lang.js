/*
 * The page's language. The Chinese text stands in index.html and app.js; here is
 * the English for each piece, found by that text, as i18n.lua does it the other
 * way round. The Kindle sends the page with lang="en" when its own screens are
 * English (webserver.lua), because the messages it sends are in that language.
 * The offline copy follows the browser.
 *
 * {0} is the first value, {0|card|cards} a number with its noun.
 */
(function () {
    "use strict";

    var EN = {
        // Page frame
        "Kindle Anki 转换器": "Kindle Anki converter",
        "页面": "Pages",
        "导入": "Import",
        "卡包": "Packs",
        "Anki 同步": "Anki sync",
        "正在连接 Kindle…": "Connecting to the Kindle…",
        "已连接": "Connected",
        "连不上": "No answer",
        "连不上 Kindle。看看它是不是休眠了，或导入网页已经关闭；在 Kindle 上重新打开，地址和这里一致就能接着用。":
            "The Kindle does not answer. It may be asleep, or its import page was closed. Open the page there again; if the address is the same, you can go on here.",
        "建议换到 Safari 里打开": "Better open this in Safari",
        "建议换到手机浏览器里打开": "Better open this in your phone's browser",
        "在{0}里选文件可能不方便。点右上角「···」，选「在 Safari 中打开」。":
            "Choosing files can be awkward in {0}. Tap ··· at the top right, then Open in Safari.",
        "在{0}里选文件可能不方便。点右上角「···」，选「在浏览器打开」。":
            "Choosing files can be awkward in {0}. Tap ··· at the top right, then Open in browser.",
        "微信": "WeChat",
        "钉钉": "DingTalk",
        "支付宝": "Alipay",
        "微博": "Weibo",
        "飞书": "Lark",

        // Import: the file
        "选择 .apkg 文件": "Choose an .apkg file",
        "在 Anki 里用「文件 → 导出」得到": "Made in Anki with File → Export",
        "选好后，给每种笔记指定正面和背面，就能发到 Kindle。文件只在这个浏览器里转换，不会发到别的服务器。":
            "Then choose the front and back of each note type, and send. The file is converted in this browser and goes to no other server.",
        "只在本机转换，不上传": "Converts here, uploads nothing",
        "选好后，给每种笔记指定正面和背面，再下载 .zip，用 USB 拷进 Kindle。":
            "Then choose the front and back of each note type, download the .zip, and copy it to the Kindle over USB.",
        "这个浏览器解不开 .apkg（需要较新的 Chrome、Edge、Safari 或 Firefox）。":
            "This browser cannot open an .apkg. It takes a recent Chrome, Edge, Safari or Firefox. ",
        "用新版浏览器打开这个文件再试。": "Open this file in a newer browser and try again.",
        "可以换个浏览器，或用电脑版转换器。": "Try another browser, or the offline converter on a computer.",
        "正在转换，等它完成再换文件。": "Converting. Wait until it is done before you choose another file.",
        "页面脚本没有加载完整（apkg.js 或 convert.js）。刷新本页再试。":
            "Part of this page did not load (apkg.js or convert.js). Reload it and try again.",
        "这不是 .apkg 文件。在 Anki 里用「导出」生成 .apkg。": "This is not an .apkg file. Make one in Anki with Export.",
        "正在读取…": "Reading…",
        "换一个": "Change",
        "读不了《{0}》，可能没下载完整，或不是 Anki 导出的。在 Anki 里重新导出一次，勾上「支持旧版本 Anki」再试。\n详情：{1}":
            "Cannot read “{0}”. It may be incomplete, or not an export from Anki. Export it again with “Support older Anki versions” ticked.\nDetails: {1}",
        "浏览器读不了所选文件。": "The browser cannot read this file.",

        // Import: a new version of the plugin
        "更新包已送到。请在 Kindle 屏幕上点「安装」。": "The update has arrived. Tap Install on the Kindle's screen.",
        "Kindle 没收下这个更新包：{0}": "The Kindle did not accept this update: {0}",

        // Import: the fields
        "卡包名称": "Pack name",
        "留空就用文件名": "Empty: the file's name",
        "每种笔记选好正面和背面": "Choose front and back for each note type",
        "字段{0}": "Field {0}",
        "{0} 放{1}": "{0} on the {1}",
        "例如 {0}": "e.g. {0}",
        "正面": "Front",
        "背面": "Back",
        "这个文件里没有能识别的笔记类型。": "There is no note type in this file that can be used.",
        "（图片）": "(image)",
        "Anki 的图片遮挡卡暂不支持，转换时会跳过。": "Image occlusion cards are not supported and will be skipped.",
        "、": ", ",
        "，": ", ",
        "还没选字段": "Choose fields",
        "还差正面字段": "Front missing",
        "还差背面字段": "Back missing",
        "（这个字段在第一条笔记里是空的）": "(this field is empty in the first note)",
        "问题会显示在这里": "The question appears here",
        "答案会显示在这里": "The answer appears here",

        // Import: convert and send
        "发送到 Kindle": "Send to Kindle",
        "下载 .zip": "Download .zip",
        "转换并下载 .zip": "Convert and download .zip",
        "用 USB 线连上 Kindle，把这个 zip 拷进 Kindle（放哪个文件夹都行），再在 Kindle 上打开：工具 → Kindle Anki → 导入卡包 → Kindle 里已有的卡包文件，选中它。":
            "Connect the Kindle over USB and copy this zip onto it, into any folder. Then open on the Kindle: Tools → Kindle Anki → Import packs → A file already on this Kindle, and choose it.",
        "笔记类型不支持": "unsupported note type:",
        "非主模板": "not the first card of its note:",
        "缺少牌组": "deck missing:",
        "正面为空": "empty front:",
        "背面为空": "empty back:",
        "选项不足": "too few options:",
        "无法识别答案": "unclear answer:",
        "图片遮挡卡": "image occlusion:",
        "填空编号对不上": "cloze number not found:",
        "认不出笔记类型。给它勾上正面和背面字段再转。":
            "The note type is not known. Choose its front and back fields and try again.",
        "每条笔记只导入第一张卡，反向卡会跳过。":
            "Only the first card of each note is imported; reversed cards are skipped.",
        "导出文件里找不到卡片所在的牌组。在 Anki 里重新导出整个牌组。":
            "The export does not contain the cards' deck. Export the whole deck from Anki again.",
        "勾选的正面字段既没有文字也没有图片。换一个正面字段再转。":
            "The fields chosen for the front have neither text nor an image. Choose another front field.",
        "勾选的背面字段既没有文字也没有图片（只有音频也算空）。给背面换一个有内容的字段。":
            "The fields chosen for the back have neither text nor an image (sound alone counts as empty). Choose another back field.",
        "选择题读不出两个以上选项。检查选项字段。":
            "Fewer than two options were found in the multiple-choice cards. Check the options field.",
        "选择题的答案读不出来。检查答案字段。":
            "The answer of the multiple-choice cards could not be read. Check the answer field.",
        "Anki 的图片遮挡卡暂不支持。": "Image occlusion cards are not supported.",
        "这些卡的填空编号在正面字段里找不到，可能是填空写法有误或 Anki 留下的空卡。在 Anki 里用「工具 → 检查空卡片」清理后重新导出。":
            "The front field does not contain the cloze number of these cards: a mistake in the cloze, or an empty card left over in Anki. Clean up in Anki with Tools → Empty Cards and export again.",
        "这个 .apkg 里没有卡片。在 Anki 里选中有卡片的牌组再导出。":
            "This .apkg has no cards. In Anki, choose a deck that has some and export it.",
        "没有可导入的卡片：{0} 张全部跳过（{1}）。": "Nothing to import: {0|card|cards} skipped ({1}). ",
        "先选一个能读取的 .apkg 文件。": "Choose an .apkg file that can be read first.",
        "「{0}」还没选好：正面和背面字段每项至少一个。": "“{0}” is not ready: it needs at least one field for the front and one for the back.",
        "{0} 张卡片，{1} 个牌组": "{0|card|cards}, {1|deck|decks}",
        "，图片 {0} 张": ", {0|image|images}",
        "。跳过 {0} 张（{1}）": ". Skipped {0} ({1})",
        "正在发送到 Kindle…": "Sending to the Kindle…",
        "新文件里少了 {0} 张 Kindle 上已有的卡。\n仍然更新吗？少的这些卡和进度会被移除，另外 {1} 张保留进度。":
            "The new file lacks {0|card that is|cards that are} on the Kindle.\nUpdate anyway? They are removed with their progress. {1} others keep theirs.",
        "正在转换…": "Converting…",
        "没有更新，Kindle 上还是原来的卡包。": "Not updated. The pack on the Kindle is as it was.",
        "Kindle 上已经有另一个也叫《{0}》的卡包，这次没有发送。\n请给这个卡包换个标题，或先在「卡包」里删除那一个。":
            "Not sent: the Kindle has a different pack that is also called “{0}”.\nGive this one another name, or delete that one under Packs.",
        "已更新 Kindle 上的《{0}》：{1} 张卡保留了进度，新增 {2} 张": "Updated “{0}” on the Kindle: {1|card|cards} kept their progress, {2} added",
        "，移除 {0} 张": ", {0} removed",
        "。": ".",
        "已发送到 Kindle：《{0}》，{1}。\n在 Kindle 上打开「我的卡包」就能开始学。":
            "Sent to the Kindle: “{0}”, {1}.\nChoose Open packs on the Kindle to start studying.",
        "Kindle 没收下这个卡包：{0}": "The Kindle did not take this pack: {0}",
        "没有说明原因": "no reason given",
        "已下载 {0}：{1}。": "Downloaded {0}: {1}.",

        // Packs
        "Kindle 上还没有卡包。": "No packs on the Kindle yet.",
        "导入一个": "Import one",
        "{0} 张卡片": "{0|card|cards}",
        "删除": "Delete",
        "删除 {0}": "Delete {0}",
        "学习进度和 AI 对话会一起删除，无法恢复。": "Its progress and AI chats are deleted with it. This cannot be undone.",
        "取消": "Cancel",
        "删除这个卡包": "Delete this pack",
        "正在删除…": "Deleting…",
        "已删除《{0}》。": "Deleted “{0}”.",
        "没删掉《{0}》：{1}": "Could not delete “{0}”: {1}",
        "没删掉《{0}》：连不上 Kindle。": "Could not delete “{0}”: the Kindle does not answer.",
        "Kindle 没有说明原因": "the Kindle gave no reason",

        // Anki sync
        "配对码": "Pairing code",
        "Kindle 屏幕上的 4 位数": "4 digits on the Kindle",
        "继续": "Continue",
        "立即同步": "Sync now",
        "选牌组": "Choose decks",
        "更换连接": "Change",
        "断开": "Disconnect",
        "选择要放到 Kindle 的牌组": "Choose the decks for the Kindle",
        "选上级牌组，会带上它下面的所有子牌组。": "A deck brings all its subdecks along.",
        "选好了，现在取卡": "Done: get these decks now",
        "返回": "Back",
        "Kindle 和哪里同步？": "Where does the Kindle sync?",
        "我设备上的 Anki": "My own Anki",
        "推荐": "recommended",
        "非官方": "unofficial",
        "同步服务器": "Sync server",
        "自己搭的": "your own",
        "在电脑或 NAS 的 Anki 里打开「工具 → Kindle 同步…」，点「配对新设备」，把那里显示的填到下面。":
            "In Anki on the computer or NAS, open Tools → Kindle Anki Sync… and click Pair a new device. Enter here what it shows.",
        "地址": "Address",
        "连接": "Connect",
        "Anki 在手机上？": "Anki is on your phone?",
        "安卓：打开手机上的 Kindle Anki，点「配对新设备」。iPhone 上的 Anki 不让别的程序连接，请用电脑或 NAS。":
            "Android: open Kindle Anki on the phone and tap Pair a new device. Anki on the iPhone lets no other app in; use a computer or NAS.",
        "这台 Kindle 还没装直接登录要用的同步程序 kindle-anki-engine，装法见用户指南。":
            "This Kindle lacks kindle-anki-engine, the program needed to log in directly. The user guide says how to install it.",
        "这不是官方提供的登录方式。AnkiWeb 的条款只允许 Anki、AnkiMobile、AnkiDroid 和 AnkiUniversal 连接。在这里登录，你的账号可能被停用或删除，这个功能也可能随时失效。卡片很重要的话，先在电脑的 Anki 里导出备份。":
            "This is not an official way to log in. AnkiWeb's terms allow only Anki, AnkiMobile, AnkiDroid and AnkiUniversal to connect. If you log in here, your account may be suspended or deleted, and this may stop working at any time. If your cards matter to you, export a backup from Anki on a computer first.",
        "我知道，愿意承担这个风险": "I understand and accept this risk",
        "服务器": "Server",
        "邮箱": "Email",
        "用户名": "User name",
        "密码": "Password",
        "密码传到 Kindle 时没有加密，只在家里的 Wi-Fi 用。Kindle 不保存密码，但会留下登录钥匙，拿到 Kindle 的人能用它看到你的卡片。":
            "The password travels to the Kindle unencrypted, so do this only on your home Wi-Fi. The Kindle does not save it, but keeps a login key; whoever has the Kindle can use that to see your cards.",
        "登录": "Log in",
        "取回进度": "Progress",
        "加卡和改卡在 Anki 或": "Add and edit cards in Anki or on the",
        "AnkiWeb 官网": "AnkiWeb site",
        "上做。": ".",
        "正在问 Kindle…": "Asking the Kindle…",
        "没办成：连不上 Kindle。": "Not done: the Kindle does not answer.",
        "Kindle 正在处理…": "The Kindle is working…",
        "{0}\n做完之前 Kindle 不会自动休眠。要停下，点一下 Kindle 的屏幕。":
            "{0}\nThe Kindle stays awake until this is done. To stop, tap its screen.",
        "Kindle 上的同步结束了，结果看 Kindle 屏幕。": "The sync on the Kindle is over. Its screen says how it went.",
        "Kindle 没有回应。看看 Kindle 屏幕上怎么说，再填配对码回到这里。":
            "The Kindle does not answer. See what its screen says, then enter the pairing code to come back here.",
        "Kindle 上重新打开过这个网页，配对码变了。请填屏幕上的新配对码。":
            "The page was opened again on the Kindle, so the pairing code changed. Enter the new one from its screen.",
        "连接到": "Connected to",
        "Anki（{0}）": "Anki ({0})",
        "上次同步": "Last sync",
        "还没有同步过": "never",
        "没送出的刷题记录": "Reviews not sent",
        "{0} 条": "{0}",
        "有，下次同步送出": "some; the next sync sends them",
        "没有": "none",
        "{0} 张，可学 {1}": "{0|card|cards}, {1} today",
        "{0} / {1} 张，可学 {2}": "{0} / {1|card|cards}, {2} today",
        "卡片和图片": "Cards and images",
        "还没取完，点「立即同步」接着取": "not all here yet; Sync now gets the rest",
        "{0} 张": "{0|card|cards}",
        "只是地址变了就不填": "Only to pair again",
        "6 位数": "6 digits",
        "填 Kindle 弹窗里显示的 4 位配对码。": "Enter the 4-digit pairing code shown on the Kindle.",
        "请填写 Anki 里显示的地址。": "Enter the address shown in Anki.",
        "请填写 Anki 里显示的配对码。": "Enter the pairing code shown in Anki.",
        "正在连接…": "Connecting…",
        "请填写同步服务器的地址。": "Enter the address of the sync server.",
        "请填写账号和密码。": "Enter the account and the password.",
        "请先看完上面的提示，并勾选接受风险。": "Read the notice above and accept the risk first.",
        "正在把登录信息交给 Kindle…": "Handing the login to the Kindle…",
        "正在读取牌组…": "Getting the list of decks…",
        "至少选一个牌组。": "Choose at least one deck.",
        "正在交给 Kindle…": "Telling the Kindle…",
        "还有 {0} 条刷题记录没有交给 Anki，断开后会丢失。\n\n":
            "{0|review has|reviews have} not reached Anki yet and will be lost.\n\n",
        "上次同步的刷题记录还没送到同步服务器，断开后会丢失。\n\n":
            "The reviews from the last sync have not reached the sync server yet and will be lost.\n\n",
        "断开后，Kindle 会忘掉这个账号，并移除同步来的牌组。Anki 里的卡片不受影响。\n确定断开吗？":
            "The Kindle will forget this account and remove the synced decks. The cards in Anki stay as they are.\nDisconnect?",
        "正在断开…": "Disconnecting…",
        "已断开。": "Disconnected.",

        // AI
        "服务商": "Service",
        "接口地址": "Address",
        "API 密钥": "API key",
        "模型": "Model",
        "获取模型": "Get models",
        "可用的模型": "Models to choose from",
        "提示词": "Prompt",
        "可不填": "Optional",
        "保存到 Kindle": "Save to Kindle",
        "密钥只存在 Kindle 上，这个网页读不回来。传输没有加密，只在家里的 Wi-Fi 用。":
            "The key is kept on the Kindle only; this page cannot read it back. It travels unencrypted, so do this only on your home Wi-Fi.",
        "保持不变": "Unchanged",
        "这台 Kindle 已经设置过 AI。只改要改的，其他不用动。":
            "AI is set up on this Kindle. Fill in only what you want to change.",
        "选服务商，填它的密钥和配对码，再选一个模型。":
            "Choose a service, enter its API key and the pairing code, then choose a model.",
        "获取后选，或自己填": "Choose or type",
        "填服务商的接口地址。": "Enter the address of the service.",
        "先填 API 密钥。": "Enter the API key first.",
        "正在获取…": "Asking…",
        "取到 {0} 个模型。点一个，或在「模型」里输入几个字来找。":
            "{0|model|models} found. Tap one, or type part of a name under Model to find it.",
        "还没有改任何内容。": "Nothing is changed yet.",
        "先选一个模型，或者自己填模型名称。": "Choose a model first, or type its name.",
        "正在保存…": "Saving…",
        "已保存到 Kindle。": "Saved to the Kindle.",
        "\n服务商：{0}": "\nService: {0}",
        "\n模型：{0}": "\nModel: {0}",
        "\n密钥：{0}": "\nKey: {0}",
        "没保存：{0}": "Not saved: {0}",
        "连不上 Kindle。": "The Kindle does not answer.",
    };

    var root = document.documentElement;
    if (window.KINDLE_ANKI_STANDALONE === true || location.protocol === "file:") {
        root.lang = /^zh\b/i.test(navigator.language || "zh") ? "zh-CN" : "en";
    }
    var english = root.lang === "en";

    function T(text) {
        var values = arguments;
        var words = english && Object.prototype.hasOwnProperty.call(EN, text) ? EN[text] : text;
        return words.replace(/\{(\d)(?:\|([^|}]*)\|([^}]*))?\}/g, function (_all, index, one, many) {
            var value = values[Number(index) + 1];
            return one === undefined ? value : value + " " + (Number(value) === 1 ? one : many);
        });
    }

    // What stands in index.html itself.
    function translatePage() {
        document.title = T(document.title);
        var walker = document.createTreeWalker(document.querySelector(".wrap"), NodeFilter.SHOW_TEXT);
        while (walker.nextNode()) {
            var node = walker.currentNode, text = node.data.trim();
            if (text) node.data = node.data.replace(text, function () { return T(text); });
        }
        ["placeholder", "aria-label"].forEach(function (name) {
            document.querySelectorAll("[" + name + "]").forEach(function (element) {
                element.setAttribute(name, T(element.getAttribute(name)));
            });
        });
    }

    if (english) translatePage();
    // An English page stays hidden until here, or it would show in Chinese first.
    root.setAttribute("data-ready", "");
    window.KINDLE_ANKI_TEXT = T;
})();
