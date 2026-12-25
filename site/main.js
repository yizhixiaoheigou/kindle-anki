(function () {
  "use strict";

  var REPO = "yizhixiaoheigou/kindle-anki";
  var RELEASE_URL = "https://github.com/" + REPO + "/releases";
  var API_RELEASE = "https://api.github.com/repos/" + REPO + "/releases/latest";
  // The files under download/, written into the page by scripts/assemble-site.py:
  // { plugin: { name, version, size }, … }. Without a release there are none, and
  // the page sends people to GitHub.
  var HERE = JSON.parse($("release-files").textContent) || null;

  var COPY = {
    zh: {
      page_title: "Kindle Anki — 在墨水屏上安静刷你的 Anki 卡片",
      lang_btn: "EN",
      nav_experience: "刷题体验",
      nav_sync: "同步与导入",
      nav_download: "文件下载",
      nav_ai_setup: "AI 帮装",
      nav_converter: "本地转换器",
      nav_faq: "问答",
      hero_title: "在墨水屏上安静刷题，<br>成绩回到你的 Anki。",
      hero_lead: "给已越狱、装有 KOReader 的 Kindle 用的开源刷题插件。把手机放远一点，没有消息弹窗，离线也能刷；遇到真不会的题，还能直接在墨水屏上点「AI 解析」针对这道题追问，刷完按作答日期把成绩交回 Anki。",
      cta_download: "前往下载插件",
      cta_converter: "在线转换 .apkg",
      hero_meta: "开源免费 · 我们不收集你的卡片 · 非官方 Anki 产品",
      demo_hint: "点下面选项，直接试刷 3 道题",
      exp_heading: "把手机放远一点，只留题目和思考。",
      exp_sub: "从全屏排版、错题解析到离线排期，每一处都按墨水屏的特性重做，而不是把网页硬塞进电纸书。",
      feat1_title: "刷题像做一本纸质真题册",
      feat1_body: "带选项的笔记自动识别成单选或多选题：直接点 A–D 判对错，答错时标出你选的和正确答案，下方紧跟解析。普通问答、填空（Cloze）、带图卡片、加粗、上下标和常见公式（如 f<sub>ck</sub>、分式与根号）都能自然阅读；手滑评错了随时撤销，退回本轮开头也行。",
      feat1_p1: "背面如果重复写了整道题干，答案页会自动略去，少翻一屏",
      feat1_p2: "四个评分按钮直标下次出现间隔，按错时一键撤销上一张",
      feat1_p3: "遇到看不懂的题，可按需调用自己的 AI 接口追问解析",
      cap_library: "今日剩余张数与牌组来源分明",
      cap_answer: "判错标记、解析与四档间隔一屏看全",
      feat2_title: "打字和选字段，全部交给手机",
      feat2_body: "在电纸书上敲网址、填密钥、挑字段太折磨人。点开插件自带的二维码，手机连同一个家里 Wi-Fi 扫一下，就能在浏览器里打开同一套暖纸管理页：选 .apkg 文件、对照实时墨水屏预览指定正反面、管理 Anki 同步牌组、安全写入 AI 密钥。",
      feat2_p1: "文件完全在手机或电脑浏览器本地解包，不经过任何外部服务器",
      feat2_p2: "直接支持 Anki 默认新版 .apkg 和旧版导出格式",
      feat2_p3: "管理同步与 AI 设置受 Kindle 屏幕上的 4 位配对码保护",
      cap_phone_import: "扫码选字段，即时看墨水屏效果",
      cap_phone_anki: "在手机上选牌组、看进度、一键同步",
      feat3_title: "远离手机也不卡壳，不会的题直接问 AI",
      feat3_body: "把手机放远了，遇到真没看懂的题怎么办？不用再把手机拿回来查资料、顺手刷走半小时。直接点屏幕底部的「AI 解析」，插件会把当前题目的题干、选项、答案和图片一并带给 AI，让你在墨水屏上直接围绕这道题多轮追问。",
      feat3_p1: "自动带入整道题的文字与图片，不用手动抄题；想问什么，用九键拼音直接在 Kindle 上打",
      feat3_p2: "支持连续追问，对话按卡片保存在 Kindle 上，下次复习到同一张还能接着看",
      feat3_p3: "可选 DeepSeek、通义千问、OpenAI、Claude 等常见服务商或任意兼容接口，扫码选模型填一次密钥、只存本机、不进卡包",
      ai_showcase: {
        title: "AI 解析",
        subtitle: "已自动附带当前题目与答案",
        ctxLabel: "当前卡片：",
        ctxText: "在标准大气压下，纯净水的沸点是 100 ℃。",
        turns: [
          {
            q: "你：为什么到高原上水不到 100 ℃ 就开了？",
            a: "水的沸点和周围大气压直接相关。高原海拔高、空气稀薄、气压低，水分子不需要那么高的温度就能挣脱液面变成水蒸气，所以拉萨一带水在 88 ℃ 左右就会沸腾。"
          },
          {
            q: "你：那用高压锅为什么就能把饭煮熟？",
            a: "高压锅把锅盖密封起来，水蒸气排不出去，锅内气压升高，水的沸点反而被推高到 110–120 ℃，食物就熟得快又透。"
          }
        ],
        btnAsk: "继续追问",
        btnBack: "返回卡片"
      },
      sync_heading: "你的卡片放在哪？点一下看最省心的用法。",
      sync_sub: "Kindle 端的操作完全一致，按你平时主力使用 Anki 的设备选一条路线就行；也支持 Kindle 自己直接同步（见最后一项并先了解风险）。",
      way_desktop: "电脑上的 Anki",
      way_nas: "家里的 NAS",
      way_android: "安卓 AnkiDroid",
      way_iphone: "只有 iPhone",
      way_apkg: "只有 .apkg 文件",
      way_direct: "Kindle 直接同步 <small>非官方</small>",
      dl_heading: "需要下载哪些文件？",
      dl_sub: "大多数人只需要装前两个。所有安装包都在 GitHub Releases 免费提供。",
      dl_all_btn: "前往 GitHub Releases 下载",
      dl_sub_here: "大多数人只需要装前两个。点文件旁边的按钮，直接从本站下载；下载慢的话，也可以去 GitHub。",
      dl_plugin_btn: "下载 Kindle 插件",
      dl_get: "下载",
      dl_none: "暂未提供",
      dl_go: "去下载安装包",
      files: [
        {
          title: "Kindle 插件",
          tag: "必装",
          tagClass: "required",
          key: "plugin",
          file: "kindleanki.koplugin-v*.zip",
          desc: "解压后把 kindleanki.koplugin 文件夹拷进 Kindle 的 koreader/plugins/，完全退出 KOReader 再打开即可。"
        },
        {
          title: "电脑 Anki 同步插件",
          tag: "推荐",
          tagClass: "",
          key: "addon",
          file: "kindle-anki-sync-v*.ankiaddon",
          desc: "给 Mac / Windows / Linux 的桌面版 Anki（25.07.5+）用。双击安装后重启 Anki，整套牌组离线同步。"
        },
        {
          title: "安卓手机同步应用",
          tag: "按需",
          tagClass: "",
          key: "android",
          file: "Kindle-Anki-Android-v*.apk",
          desc: "给主力用 AnkiDroid 的安卓用户。受限于 AnkiDroid 接口，每次取今天与后两天的卡片，建议每天同步。"
        },
        {
          title: "离线电脑转换器",
          tag: "无 Wi-Fi 备用",
          tagClass: "",
          key: "converter",
          file: "Kindle-Anki-converter-v*.html",
          desc: "没有 Wi-Fi 时双击在电脑浏览器本地把 .apkg 转成卡包，再用 USB 拷进 Kindle（和本页内置转换器相同）。"
        },
        {
          title: "Kindle 独立同步程序",
          tag: "非官方 · 不推荐",
          tagClass: "caution",
          key: "engine",
          file: "kindle-anki-engine-v*.zip",
          desc: "用于连接自建同步服务器，或让 Kindle 直接登录 AnkiWeb。直接登录不符合 AnkiWeb 条款，账号可能被停用，使用前请先备份。"
        }
      ],
      ai_setup_title: "不想自己一步步折腾？<br>直接让你的 AI 助手替你装。",
      ai_setup_body: "我们写好了一份专门给 AI 读的严谨安装手册：它会自动识别你的 Kindle 挂载状态、区分 USB 网卡模式、只操作 U 盘分区、绝不碰系统和你的个人数据。你只需要插上 USB 线，把右边这句话发给任意 AI 助手即可。",
      ai_doc_label: "查看完整 AI 安装指令页",
      ai_prompt_label: "复制后直接发给 Claude / ChatGPT / DeepSeek / 豆包等助手",
      ai_prompt: "请严格按照这个文档，帮我把 Kindle Anki 装到我的 Kindle 上（我已用 USB 线连好电脑）：\nhttps://github.com/yizhixiaoheigou/kindle-anki/blob/main/docs/SETUP_WITH_AI.zh_CN.md",
      ai_copy_btn: "一键复制这句话",
      ai_copied_btn: "已复制，直接发给 AI 助手即可",
      conv_title: "手里有 .apkg，想先试试转换效果？",
      conv_body: "打开内置的本地转换器，选一个你的牌组试试看：哪些卡片能转、在 Kindle 墨水屏上长什么样，当场就能预览并导出 .kindle-anki.zip。全程 100% 在你自己的浏览器内存里运行，文件绝不上传任何服务器。",
      conv_btn: "打开本地 .apkg 转换器",
      conv_note: "无需安装 · 断网也能离线另存使用",
      faq_heading: "开始之前，先把话说清楚。",
      faq_sub: "不夸大、不藏着掖着——下面这些前提和限制，装之前花 30 秒了解一下。",
      faq1_q: "我的 Kindle 没越狱能用吗？",
      faq1_a: "不能。Kindle Anki 是运行在 KOReader 上的插件，需要一台已经越狱并装好 KOReader 的 Kindle。本项目不提供越狱教程，是否越狱由你自行决定并承担风险。推荐使用 KOReader v2026.07 或更新版本以直接显示图片与格式。",
      faq2_q: "哪些 Anki 卡片类型暂时不支持？",
      faq2_a: "音频卡、图片遮挡（Image Occlusion）以及依赖自定义脚本交互的复杂模板无法在墨水屏上呈现，建议留在 Anki 里刷。数学公式会自动转为带上下标的可读字符，表格以纯文字显示。",
      faq3_q: "数据安全吗？会上传我的卡片或密码吗？",
      faq3_a: "我们收不到你的卡片和密码。导入卡包、和你自己的 Anki 同步，都只在你家的 Wi-Fi 里进行。有两件事会把内容发到外面，都要你自己开启：用「AI 解析」时，这张卡片的文字、图片和你的提问会发给你选的 AI 服务商；让 Kindle 直接登录 AnkiWeb 时，账号密码和卡片会在 Kindle 与 AnkiWeb 之间传送。家里 Wi-Fi 内的传输没有加密，请不要在公共 Wi-Fi 下使用。",
      faq4_q: "和官方 Anki 是什么关系？开源吗？",
      faq4_a: "完全开源，但与 Anki（Ankitects）、AnkiDroid、亚马逊或 KOReader 官方均无关联、背书或赞助关系。核心工具采用 MIT 许可，KOReader 插件、Anki 插件、安卓应用和同步引擎采用 AGPL-3.0-or-later 许可。",
      footer_disclaimer: "非官方开源项目 · 本站用 Cloudflare 统计访问量，并记录下载和检查更新的次数，不记录你是谁，也不收集你的卡片。Anki 与 Kindle 均为各自所有者的商标。",
      foot_releases: "发布下载",
      foot_guide: "使用指南",
      foot_security: "安全与端口",
      foot_changelog: "更新日志",
      foot_converter: "本地转换器",
      demo_show_answer: "不会，看答案",
      demo_reveal: "显示答案",
      demo_ai_btn: "AI 解析",
      demo_ai_sub: "已自动带入本题上下文",
      demo_ai_followup: "继续追问一句",
      demo_ai_back: "返回题目",
      demo_undo: "撤销上一张",
      demo_skip: "跳过，不评分",
      demo_right: "答对了",
      demo_wrong: "答错了",
      demo_should_be: "应选 ",
      demo_tag_right: "正确",
      demo_tag_yours: "你选的",
      demo_done_title: "这 3 张都刷完了",
      demo_done_sub: "在真实的 Kindle 上，此刻可以接着刷下一个牌组，或点一次「同步」把刚才的成绩交回 Anki。",
      demo_restart: "再来一轮",
      ratings: [
        { key: "again", label: "重来", interval: "10 分钟" },
        { key: "hard", label: "困难", interval: "1 天" },
        { key: "good", label: "良好", interval: "4 天" },
        { key: "easy", label: "简单", interval: "9 天" }
      ],
      cards: [
        {
          type: "choice",
          deck: "唐诗三百首",
          question: "“床前明月光”的下一句是什么？",
          options: [
            "疑是地上霜",
            "举头望明月",
            "低头思故乡",
            "春眠不觉晓"
          ],
          correct: 0,
          explain: "出自唐代李白《静夜思》：“床前明月光，<strong>疑是地上霜</strong>。举头望明月，低头思故乡。”",
          ai: [
            { q: "你：为什么诗里写“疑是地上霜”，不说雪？", a: "秋夜月光清冷发白，薄薄铺在床前地面上，像一层刚凝结的秋霜，比大雪更显安静、微凉，也正好点出游子秋夜思乡的心境。" },
            { q: "你：这里的“床”指的是现在的床吗？", a: "古诗里“床”常指卧具，也有一说指庭院里的井栏（井床）或胡床；无论哪一种，都是诗人深夜独处望月时的思乡画面。" }
          ]
        },
        {
          type: "qa",
          deck: "英语入门",
          question: "Hello",
          explain: "<strong>你好；喂</strong><br>最常用的英语问候语。<br>例句：<strong>Hello</strong>, nice to meet you!（你好，很高兴认识你！）",
          ai: [
            { q: "你：Hello 和 Hi 用起来有什么区别？", a: "<strong>Hello</strong> 最通用，对陌生人、老师、同事或朋友都礼貌得体；<strong>Hi</strong> 更轻松随口，常用于熟人或朋友之间。" },
            { q: "你：接电话时也能说 Hello 吗？", a: "可以，英语里接电话最自然的开场白就是一句 <strong>Hello?</strong>（相当于中文的“喂？”）。" }
          ]
        },
        {
          type: "cloze",
          deck: "生活常识",
          before: "在标准大气压下，纯净水的沸点是 ",
          answer: "100",
          after: " ℃。",
          explain: "标准大气压下，纯净水在 <strong>0 ℃</strong> 结冰，在 <strong>100 ℃</strong> 沸腾。",
          ai: [
            { q: "你：为什么高原上水不到 100 ℃ 就开了？", a: "海拔越高，大气压越低，水分子更容易变成水蒸气，所以沸点会降低——例如海拔 3600 米的拉萨，水约 <strong>88 ℃</strong> 就会沸腾。" },
            { q: "你：那用高压锅为什么能煮熟？", a: "密封加压后锅内气压高于标准大气压，沸点反而升到 <strong>110–120 ℃</strong>，米饭和肉类就更容易熟透。" }
          ]
        }
      ],
      ways: {
        desktop: {
          title: "电脑上的 Anki（Mac / Windows / Linux）",
          badge: "最推荐 · 全牌组离线",
          badgeKind: "ok",
          summary: "在电脑上的官方 Anki 里装好同步插件，Kindle 在家里 Wi-Fi 下取走整套牌组，断网刷一两周，再同步时 Anki 按作答日期逐条记账，并由 Anki 同步到你的手机。",
          steps: [
            "先在 Anki 里选「文件 → 导出」存一份 .colpkg 备份。",
            "双击安装 kindle-anki-sync.ankiaddon（需 Anki 25.07.5+），重启 Anki。",
            "在 Anki 点「工具 → Kindle 同步… → 配对新设备」，记下地址和 6 位配对码。",
            "在 Kindle（或扫码后的手机网页）填入地址和配对码，勾选牌组即可同步。"
          ],
          needLabel: "需要下载的安装包",
          needValue: "kindleanki.koplugin.zip<br>kindle-anki-sync.ankiaddon",
          offlineLabel: "离线排期能力",
          offlineValue: "整套牌组全量同步，本机按你的 FSRS / SM-2 算排期",
          primaryText: "去 Releases 下载安装包",
          primaryHref: RELEASE_URL,
          secondaryText: "查看电脑同步详细指南",
          secondaryHref: "https://github.com/yizhixiaoheigou/kindle-anki/blob/main/docs/USER_GUIDE.zh_CN.md#5-与自己的-anki-同步"
        },
        nas: {
          title: "一直开着的 NAS",
          badge: "免开电脑 · 全牌组离线",
          badgeKind: "ok",
          summary: "不想每次同步都开电脑？在 NAS 上用容器跑一个官方 Anki，它 24 小时待命，随时和 Kindle 局域网同步并经 AnkiWeb 与手机保持一致。",
          steps: [
            "在 NAS 上用 anki-server/compose.yaml 启动容器（支持 x86-64 与 ARM）。",
            "在浏览器打开容器自带的桌面画面，用官方 Anki 界面登录一次 AnkiWeb。",
            "在容器内的 Anki 打开「工具 → Kindle 同步… → 配对新设备」。",
            "在 Kindle 输入 NAS 局域网地址和配对码，以后随时点一下就能同步。"
          ],
          needLabel: "需要准备",
          needValue: "kindleanki.koplugin.zip<br>仓库里的 anki-server/ 容器配置",
          offlineLabel: "离线排期能力",
          offlineValue: "整套牌组全量同步，按你的 FSRS / SM-2 离线排期",
          primaryText: "查看 NAS 部署教程",
          primaryHref: "https://github.com/yizhixiaoheigou/kindle-anki/blob/main/docs/ANKI_ON_NAS.zh_CN.md",
          secondaryText: "去 Releases 下载 Kindle 插件",
          secondaryHref: RELEASE_URL
        },
        android: {
          title: "安卓手机上的 AnkiDroid",
          badge: "无需电脑 · 建议每天同步",
          badgeKind: "muted",
          summary: "主力只在安卓手机用 AnkiDroid？装上我们的轻量配套 App，它通过 AnkiDroid 的公开接口直接和 Kindle 局域网同步。",
          steps: [
            "先在 AnkiDroid 做好备份，安装 Kindle-Anki-Android.apk 并授予读写卡片权限。",
            "在手机 App 里点「配对新设备」，打开局域网服务。",
            "在 Kindle 填入手机显示的局域网地址和配对码，选好牌组取卡。",
            "每天刷完顺手点一次「立即同步」，让 AnkiDroid 登记成绩。"
          ],
          needLabel: "需要下载的安装包",
          needValue: "kindleanki.koplugin.zip<br>Kindle-Anki-Android.apk",
          offlineLabel: "注意：AnkiDroid 接口限制",
          offlineValue: "每次仅取今天和后两天（每牌组最多 500 张），适合每天同步",
          primaryText: "查看安卓安装步骤与限制",
          primaryHref: "https://github.com/yizhixiaoheigou/kindle-anki/blob/main/docs/ANDROID.zh_CN.md",
          secondaryText: "去 Releases 下载安装包",
          secondaryHref: RELEASE_URL
        },
        iphone: {
          title: "平时只有 iPhone（AnkiMobile）",
          badge: "经电脑或 NAS 中转",
          badgeKind: "muted",
          summary: "iPhone 上的官方 AnkiMobile 不允许其他 App 读取卡片或写入成绩。稳妥的做法是用一台电脑（哪怕几天开一次）或 NAS 跑 Anki，经 AnkiWeb 自动中转。",
          steps: [
            "在电脑装好免费开源的桌面版 Anki，登录和 iPhone 同一个 AnkiWeb 账号。",
            "安装 kindle-anki-sync.ankiaddon 并与 Kindle 配对。",
            "Kindle 离线刷完后同步给电脑或 NAS，再同步到 AnkiWeb，iPhone 立刻更新。"
          ],
          needLabel: "推荐组合",
          needValue: "Kindle ⇄ 电脑或 NAS 上的 Anki ⇄ AnkiWeb ⇄ iPhone",
          offlineLabel: "离线排期能力",
          offlineValue: "全牌组离线刷题，电脑不需要一直开着",
          primaryText: "查看同步完整步骤",
          primaryHref: "https://github.com/yizhixiaoheigou/kindle-anki/blob/main/docs/USER_GUIDE.zh_CN.md#5-与自己的-anki-同步",
          secondaryText: "或者：只用手机扫码导入 .apkg",
          secondaryHref: "converter.html"
        },
        apkg: {
          title: "手里只有 .apkg 文件（无需同步）",
          badge: "零依赖 · 本机 FSRS",
          badgeKind: "ok",
          summary: "还没用 Anki 客户端，只是拿到一份考试题库或单词 .apkg？手机扫 Kindle 上的二维码就能传，连 Wi-Fi 都没有也能用离线网页转换后 USB 拷进去。",
          steps: [
            "在 Kindle 点「工具 → Kindle Anki → 导入卡包 → 用手机或电脑浏览器」，出现二维码。",
            "手机连同一个家里 Wi-Fi 扫码，选定 .apkg 文件（支持 Anki 默认新版格式）。",
            "选好正面和背面字段、对照下方墨水屏预览，点「发送到 Kindle」即可开刷。",
            "卡片在 Kindle 本地按 FSRS 排期；日后更新卡包重新导入，原有进度自动保留。"
          ],
          needLabel: "只需要",
          needValue: "kindleanki.koplugin.zip（无 Wi-Fi 时另配离线 HTML 转换器）",
          offlineLabel: "进度说明",
          offlineValue: "导入卡包的进度只保存在 Kindle 上，不回传 Anki",
          primaryText: "现在就在浏览器试转 .apkg",
          primaryHref: "converter.html",
          secondaryText: "去 Releases 下载 Kindle 插件",
          secondaryHref: RELEASE_URL
        },
        direct: {
          title: "Kindle 自己直接同步（自建服务器 / 直连 AnkiWeb）",
          badge: "非官方 · 不推荐 · 风险自担",
          badgeKind: "warn",
          riskTitle: "直连 AnkiWeb 前请先了解风险",
          riskBody: "支持直接登录 AnkiWeb，但我们不推荐。AnkiWeb 的条款仅允许电脑版 Anki、AnkiMobile、AnkiDroid 和 AnkiUniversal 连接。Kindle 会如实表明身份而不伪装官方客户端，直接登录存在账号被停用或注销、功能随时失效的风险；请先导出 .colpkg 备份，优先使用电脑、NAS 或自建同步服务器。",
          summary: "加装可选的独立同步引擎（基于 Anki 原版引擎编译）后，Kindle 可以不经过电脑、NAS 或手机，直接连接你自己搭建的同步服务器，或在明确知晓并接受风险后直接登录 AnkiWeb。",
          steps: [
            "先在电脑 Anki 里导出 .colpkg 做好完整备份。",
            "下载 kindle-anki-engine.zip，把里面的 kindle-anki-engine 拷到 Kindle 的 kindle-anki/engine/ 目录。",
            "在 Kindle 点「工具 → Kindle Anki → 与 Anki 同步」，选择「自己搭的同步服务器」或「直接登录 AnkiWeb（非官方）」。",
            "密码很长时可点「改用手机或电脑填写」，扫码在浏览器里安全输入（密码只发一次，不保存在 Kindle 上，且从不向服务器覆盖整个集合）。"
          ],
          needLabel: "需要下载的安装包",
          needValue: "kindleanki.koplugin.zip<br>kindle-anki-engine.zip",
          offlineLabel: "离线排期与安全保护",
          offlineValue: "全牌组离线排期；不存密码，绝不整库覆盖服务器",
          primaryText: "查看独立同步详细步骤",
          primaryHref: "https://github.com/yizhixiaoheigou/kindle-anki/blob/main/docs/USER_GUIDE.zh_CN.md#不靠其他设备上的-anki-同步",
          secondaryText: "去 Releases 下载文件",
          secondaryHref: RELEASE_URL
        }
      }
    },
    en: {
      page_title: "Kindle Anki — Study your Anki cards calmly on e-ink",
      lang_btn: "中文",
      nav_experience: "Experience",
      nav_sync: "Sync & Import",
      nav_download: "Downloads",
      nav_ai_setup: "AI Setup",
      nav_converter: "Local Converter",
      nav_faq: "FAQ",
      hero_title: "Study Anki cards on e-ink.<br>Every review goes back.",
      hero_lead: "An open-source KOReader plugin for jailbroken Kindles. Keep your phone out of reach while studying offline — and when a card genuinely stumps you, tap AI explain right on e-ink to ask follow-up questions about that card. Reviews go back to Anki by date.",
      cta_download: "Download plugin",
      cta_converter: "Convert .apkg locally",
      hero_meta: "Free and open source · We never see your cards · Not official Anki",
      demo_hint: "Tap an option below to try 3 cards",
      exp_heading: "Put the phone aside. Keep only the question.",
      exp_sub: "Full-screen layouts, exam feedback and offline FSRS scheduling designed specifically for e-ink instead of squeezing a web page onto a reader.",
      feat1_title: "Exam questions feel like paper",
      feat1_body: "Notes with options turn into tappable single- or multiple-choice cards: pick A–D, see what was right and what you chose, and read the explanation below. Short-answer, cloze, images, bold, sub-/superscripts and readable formulas work too, with undo back to the start of the round.",
      feat1_p1: "Automatically hides repeated question text on the back so answers stay above the fold",
      feat1_p2: "Four rating buttons show exact next intervals, with instant undo for mis-taps",
      feat1_p3: "Optional AI explain using your own OpenAI-compatible endpoint and key",
      cap_library: "Today's queue and sources at a glance",
      cap_answer: "Verdict, explanation and intervals on one screen",
      feat2_title: "Let your phone do the typing",
      feat2_body: "Typing addresses, field mappings or API keys on an e-ink keyboard is slow. Scan the plugin's QR code on your home Wi-Fi to open the matching companion page in your phone's browser: convert .apkg decks with a live e-ink preview, pick synced decks or save AI keys.",
      feat2_p1: "Decks unpack strictly inside your browser; card content never touches a third-party server",
      feat2_p2: "Reads both Anki's default modern .apkg export and legacy .apkg files",
      feat2_p3: "Anki sync controls and AI settings are gated by a 4-digit pairing code on the Kindle",
      cap_phone_import: "Map fields with a live e-ink preview",
      cap_phone_anki: "Manage decks and trigger sync from your phone",
      feat3_title: "Stuck without your phone? Ask AI right on the card",
      feat3_body: "Putting your phone in another room shouldn't leave you stranded on a confusing card. Tap AI explain at the bottom of any card: the plugin sends that card's text, answer and images automatically, so you can ask targeted follow-up questions right on e-ink without picking up your phone.",
      feat3_p1: "Full card context (including images) is attached automatically — just ask what confused you",
      feat3_p2: "Supports multi-turn follow-up chats, saved per card on the Kindle for future reviews",
      feat3_p3: "Optional, with DeepSeek, Qwen, OpenAI, Claude or any compatible service — pick a model once via phone QR, key stored only on the Kindle",
      ai_showcase: {
        title: "AI explain",
        subtitle: "Card text & answer attached",
        ctxLabel: "Card: ",
        ctxText: "At standard atmospheric pressure, water boils at 100 °C.",
        turns: [
          {
            q: "You: Why does water boil below 100 °C in the mountains?",
            a: "Boiling happens when vapor pressure matches air pressure. At high altitude the air is thinner and pressure is lower, so water boils sooner — around 88 °C in Lhasa or 95 °C in Denver."
          },
          {
            q: "You: And why does a pressure cooker cook faster?",
            a: "Sealing in steam raises the pressure inside the pot, pushing water's boiling point up to roughly 115–120 °C so food cooks at a higher temperature."
          }
        ],
        btnAsk: "Ask follow-up",
        btnBack: "Back to card"
      },
      sync_heading: "Where do your cards live? Pick your path.",
      sync_sub: "The steps on the Kindle stay the same — choose whichever device holds your Anki collection, or check the last tab for standalone Kindle sync.",
      way_desktop: "Desktop Anki",
      way_nas: "Always-on NAS",
      way_android: "Android AnkiDroid",
      way_iphone: "iPhone only",
      way_apkg: ".apkg file only",
      way_direct: "Kindle direct sync <small>unofficial</small>",
      dl_heading: "What files do you need?",
      dl_sub: "Most people only need the first two. Every release artifact is published free on GitHub Releases.",
      dl_all_btn: "Open GitHub Releases",
      dl_sub_here: "Most people only need the first two. The buttons download straight from this site; if that is slow, use GitHub.",
      dl_plugin_btn: "Download the Kindle plugin",
      dl_get: "Download",
      dl_none: "Not available yet",
      dl_go: "Go to the downloads",
      files: [
        {
          title: "Kindle plugin",
          tag: "Required",
          tagClass: "required",
          key: "plugin",
          file: "kindleanki.koplugin-v*.zip",
          desc: "Unzip and copy kindleanki.koplugin into koreader/plugins/ on your Kindle, then fully exit and reopen KOReader."
        },
        {
          title: "Desktop Anki sync add-on",
          tag: "Recommended",
          tagClass: "",
          key: "addon",
          file: "kindle-anki-sync-v*.ankiaddon",
          desc: "For Mac, Windows or Linux desktop Anki (25.07.5+). Double-click to install, restart Anki, and sync whole decks offline."
        },
        {
          title: "Android companion app",
          tag: "Optional",
          tagClass: "",
          key: "android",
          file: "Kindle-Anki-Android-v*.apk",
          desc: "Syncs directly with AnkiDroid on Android. Due to AnkiDroid API limits, fetches today + next 2 days (sync daily)."
        },
        {
          title: "Offline HTML converter",
          tag: "No Wi-Fi",
          tagClass: "",
          key: "converter",
          file: "Kindle-Anki-converter-v*.html",
          desc: "Double-click on a computer to convert .apkg files locally without Wi-Fi, then copy the zip to your Kindle over USB."
        },
        {
          title: "Standalone sync engine",
          tag: "Unofficial · Not recommended",
          tagClass: "caution",
          key: "engine",
          file: "kindle-anki-engine-v*.zip",
          desc: "Connects to a self-hosted Anki sync server or logs in to AnkiWeb directly. Direct AnkiWeb login violates AnkiWeb terms and risks account suspension."
        }
      ],
      ai_setup_title: "Rather not install it by hand?<br>Let your AI assistant handle it.",
      ai_setup_body: "We maintain a strict, step-by-step setup guide written directly for AI assistants. It detects your Kindle's USB mode, touches only the user drive, never alters system files, and leaves your books untouched. Plug in USB and paste the prompt on the right.",
      ai_doc_label: "Read the full AI setup guide",
      ai_prompt_label: "Copy and send to Claude, ChatGPT, DeepSeek, or any assistant",
      ai_prompt: "Please follow this guide step by step to install Kindle Anki onto my Kindle (it is connected via USB):\nhttps://github.com/yizhixiaoheigou/kindle-anki/blob/main/docs/SETUP_WITH_AI.md",
      ai_copy_btn: "Copy prompt",
      ai_copied_btn: "Copied — paste it to your AI assistant",
      conv_title: "Have an .apkg handy? Try converting it now.",
      conv_body: "Open the built-in local converter to inspect your note types, preview how cards look on e-ink, and export a ready-to-import .kindle-anki.zip. Everything runs 100% locally in your browser — nothing is uploaded.",
      conv_btn: "Open local .apkg converter",
      conv_note: "No install · Works completely offline",
      faq_heading: "Good to know before you start.",
      faq_sub: "Clear boundaries up front — take 30 seconds to check whether this fits your setup.",
      faq1_q: "Does this work on an un-jailbroken Kindle?",
      faq1_a: "No. Kindle Anki is a KOReader plugin and requires a Kindle that is already jailbroken and running KOReader. This project provides no jailbreaking instructions; whether to jailbreak is your own decision. KOReader v2026.07 or newer is recommended for inline images and formatting.",
      faq2_q: "Which Anki cards are not supported?",
      faq2_a: "Audio clips, Image Occlusion notes and script-driven templates cannot be displayed on e-ink; study those in Anki. Math formulas convert to readable Unicode with sub-/superscripts, and tables display as plain text.",
      faq3_q: "Is my data private? Are cards uploaded anywhere?",
      faq3_a: "We never receive your cards or passwords. Importing packs and syncing with your own Anki stay inside your home Wi-Fi. Two things send data out, and only if you turn them on: AI explain sends the card's text, its images and your question to the AI service you chose; a Kindle that logs in to AnkiWeb itself exchanges your login and cards with AnkiWeb. Transfers inside your Wi-Fi are not encrypted, so do not use them on public networks.",
      faq4_q: "Is this affiliated with Anki or Amazon? What is the license?",
      faq4_a: "Completely open source, with no affiliation, endorsement or sponsorship from Anki (Ankitects), AnkiDroid, Amazon or KOReader. Core tools are MIT; the KOReader plugin, Anki add-on, Android app and sync engine are AGPL-3.0-or-later.",
      footer_disclaimer: "Unofficial open-source project · This site counts visits with Cloudflare, and how often files are downloaded and updates looked for. It does not record who you are and never gets your cards. Anki and Kindle are trademarks of their respective owners.",
      foot_releases: "Releases",
      foot_guide: "User Guide",
      foot_security: "Security & Ports",
      foot_changelog: "Changelog",
      foot_converter: "Local Converter",
      demo_show_answer: "Show me the answer",
      demo_reveal: "Show answer",
      demo_ai_btn: "AI explain",
      demo_ai_sub: "Card context attached",
      demo_ai_followup: "Ask follow-up",
      demo_ai_back: "Back to card",
      demo_undo: "Undo last",
      demo_skip: "Skip",
      demo_right: "Right",
      demo_wrong: "Not quite",
      demo_should_be: "Answer: ",
      demo_tag_right: "Right",
      demo_tag_yours: "Your choice",
      demo_done_title: "All 3 cards done",
      demo_done_sub: "On a real Kindle, you can jump into the next deck or tap Sync to send these reviews back to Anki.",
      demo_restart: "Try again",
      ratings: [
        { key: "again", label: "Again", interval: "10 min" },
        { key: "hard", label: "Hard", interval: "1 day" },
        { key: "good", label: "Good", interval: "4 days" },
        { key: "easy", label: "Easy", interval: "9 days" }
      ],
      cards: [
        {
          type: "choice",
          deck: "Quick trivia",
          question: "Which planet is known as the Red Planet?",
          options: [
            "Venus",
            "Mars",
            "Jupiter",
            "Saturn"
          ],
          correct: 1,
          explain: "<strong>Mars</strong> looks red because iron oxide (rust) covers much of its rocky surface.",
          ai: [
            { q: "You: Why is Mars red if there's no liquid water today?", a: "Ancient Mars likely had liquid water and oxygen-rich chemistry that rusted iron-bearing minerals in its crust; windstorms then spread that reddish dust across the whole planet." },
            { q: "You: Is it actually hot because it looks red?", a: "Not at all — Mars is farther from the Sun than Earth and has a thin atmosphere, so its average surface temperature is around <strong>-60 °C</strong>." }
          ]
        },
        {
          type: "qa",
          deck: "French basics",
          question: "Bonjour",
          explain: "<strong>Hello / Good day</strong> (French)<br>The everyday greeting in French.<br>Example: <strong>Bonjour</strong>, comment ça va ?",
          ai: [
            { q: "You: When do I switch from Bonjour to Bonsoir?", a: "Use <strong>Bonjour</strong> during the daytime, and switch to <strong>Bonsoir</strong> (good evening) around dusk or early evening, usually after 6 pm." },
            { q: "You: Is Bonjour polite enough for shops and strangers?", a: "Yes — in France, saying <strong>Bonjour</strong> when entering a shop or starting any conversation is considered essential good manners." }
          ]
        },
        {
          type: "cloze",
          deck: "Everyday science",
          before: "At standard atmospheric pressure, water boils at ",
          answer: "100",
          after: " °C.",
          explain: "At sea-level pressure, pure water freezes at <strong>0 °C</strong> and boils at <strong>100 °C</strong>.",
          ai: [
            { q: "You: Why does water boil below 100 °C in the mountains?", a: "Lower air pressure at high altitude makes it easier for water molecules to escape as steam — at 3,600 m, water boils near <strong>88 °C</strong>." },
            { q: "You: How does a pressure cooker reverse that?", a: "By trapping steam to raise internal pressure, pushing water's boiling point up to <strong>115–120 °C</strong> so food cooks much faster." }
          ]
        }
      ],
      ways: {
        desktop: {
          title: "Anki on a computer (Mac, Windows or Linux)",
          badge: "Recommended · Whole decks offline",
          badgeKind: "ok",
          summary: "Install the companion add-on inside desktop Anki. Your Kindle pulls whole decks over home Wi-Fi, schedules offline with your FSRS or SM-2 settings, and hands back every review by date.",
          steps: [
            "Export a .colpkg backup in Anki first (File → Export).",
            "Double-click kindle-anki-sync.ankiaddon (Anki 25.07.5+) and restart Anki.",
            "Click Tools → Kindle Anki Sync… → Pair a new device to get a LAN address and 6-digit code.",
            "Enter both on the Kindle (or via your phone browser) and pick decks to sync."
          ],
          needLabel: "What to download",
          needValue: "kindleanki.koplugin.zip<br>kindle-anki-sync.ankiaddon",
          offlineLabel: "Offline horizon",
          offlineValue: "Whole decks offline for weeks, scheduled with your FSRS / SM-2",
          primaryText: "Download from Releases",
          primaryHref: RELEASE_URL,
          secondaryText: "Read full desktop sync guide",
          secondaryHref: "https://github.com/yizhixiaoheigou/kindle-anki/blob/main/docs/USER_GUIDE.md#5-sync-with-your-own-anki"
        },
        nas: {
          title: "An always-on NAS",
          badge: "PC stays off · Whole decks offline",
          badgeKind: "ok",
          summary: "Prefer syncing whenever you pick up the Kindle without waking your PC? Run official Anki in a container on your NAS so it stays ready on your LAN 24/7.",
          steps: [
            "Start the container from anki-server/compose.yaml (x86-64 and ARM supported).",
            "Open the container's desktop screen in a browser and sign in to AnkiWeb inside Anki once.",
            "Open Tools → Kindle Anki Sync… → Pair a new device inside that Anki instance.",
            "Pair the Kindle with your NAS LAN address and tap Sync whenever you finish studying."
          ],
          needLabel: "What you need",
          needValue: "kindleanki.koplugin.zip<br>anki-server/ from this repository",
          offlineLabel: "Offline horizon",
          offlineValue: "Whole decks offline with your Anki FSRS / SM-2 options",
          primaryText: "Read NAS setup guide",
          primaryHref: "https://github.com/yizhixiaoheigou/kindle-anki/blob/main/docs/ANKI_ON_NAS.md",
          secondaryText: "Download Kindle plugin",
          secondaryHref: RELEASE_URL
        },
        android: {
          title: "AnkiDroid on Android",
          badge: "No PC needed · Sync daily",
          badgeKind: "muted",
          summary: "Keep all your cards in AnkiDroid? Our companion Android app talks to AnkiDroid's public API and syncs directly with your Kindle over home Wi-Fi.",
          steps: [
            "Back up in AnkiDroid first, install Kindle-Anki-Android.apk and grant deck permission.",
            "Open Kindle Anki on your phone and tap Pair a new device.",
            "Enter the address and pairing code on your Kindle and choose decks.",
            "Tap Sync now each day after studying so AnkiDroid records your answers."
          ],
          needLabel: "What to download",
          needValue: "kindleanki.koplugin.zip<br>Kindle-Anki-Android.apk",
          offlineLabel: "AnkiDroid API limit",
          offlineValue: "Fetches today + next 2 days (up to 500 cards/deck); sync daily",
          primaryText: "Read Android steps & limits",
          primaryHref: "https://github.com/yizhixiaoheigou/kindle-anki/blob/main/docs/ANDROID.md",
          secondaryText: "Download from Releases",
          secondaryHref: RELEASE_URL
        },
        iphone: {
          title: "iPhone only (AnkiMobile)",
          badge: "Via computer or NAS",
          badgeKind: "muted",
          summary: "AnkiMobile on iOS does not expose an API for other apps. The reliable path is running desktop Anki on a computer or NAS so AnkiWeb bridges your Kindle and iPhone.",
          steps: [
            "Install desktop Anki on a computer and sign in to the same AnkiWeb account as your iPhone.",
            "Install kindle-anki-sync.ankiaddon and pair your Kindle once.",
            "Sync the Kindle to your computer or NAS whenever convenient — AnkiWeb keeps your iPhone updated."
          ],
          needLabel: "Recommended path",
          needValue: "Kindle ⇄ Desktop or NAS Anki ⇄ AnkiWeb ⇄ iPhone",
          offlineLabel: "Offline horizon",
          offlineValue: "Whole decks offline — your computer doesn't need to stay on",
          primaryText: "Read full sync guide",
          primaryHref: "https://github.com/yizhixiaoheigou/kindle-anki/blob/main/docs/USER_GUIDE.md#5-sync-with-your-own-anki",
          secondaryText: "Or import an .apkg directly",
          secondaryHref: "converter.html?lang=en"
        },
        apkg: {
          title: ".apkg file only (no sync needed)",
          badge: "Zero setup · Local FSRS",
          badgeKind: "ok",
          summary: "Just have an exam or vocabulary .apkg file? Scan the Kindle's QR code with your phone to convert and send it over home Wi-Fi — or convert locally and copy over USB.",
          steps: [
            "On the Kindle, tap Tools → Kindle Anki → Import packs → Phone or computer browser.",
            "Scan the QR code on home Wi-Fi and choose your .apkg (modern & legacy formats supported).",
            "Assign front and back fields, verify the live e-ink preview, and tap Send to Kindle.",
            "Cards schedule locally with FSRS; re-importing an updated deck keeps existing progress."
          ],
          needLabel: "What you need",
          needValue: "kindleanki.koplugin.zip (plus offline HTML converter if no Wi-Fi)",
          offlineLabel: "Progress scope",
          offlineValue: "Progress on imported packs stays on the Kindle",
          primaryText: "Try converting an .apkg now",
          primaryHref: "converter.html?lang=en",
          secondaryText: "Download Kindle plugin",
          secondaryHref: RELEASE_URL
        },
        direct: {
          title: "Kindle direct sync (self-hosted server / AnkiWeb)",
          badge: "Unofficial · Not recommended · At your own risk",
          badgeKind: "warn",
          riskTitle: "Read before logging in to AnkiWeb directly",
          riskBody: "Direct AnkiWeb login works, but we do not recommend it. AnkiWeb's terms allow desktop Anki, AnkiMobile, AnkiDroid and AnkiUniversal only. The Kindle identifies itself honestly and never impersonates an official client; direct login carries the risk of account suspension or stoppage at any time. Back up as .colpkg first and prefer desktop Anki, NAS or a self-hosted sync server.",
          summary: "With the optional standalone engine (compiled from Anki's own engine), the Kindle can sync without a PC, NAS or phone — either with your own Anki sync server, or directly with AnkiWeb once you acknowledge the terms risk.",
          steps: [
            "Export a full .colpkg backup in desktop Anki first.",
            "Download kindle-anki-engine.zip and copy kindle-anki-engine into kindle-anki/engine/ on the Kindle.",
            "On the Kindle, tap Tools → Kindle Anki → Sync with Anki, then pick your self-hosted server or direct AnkiWeb login (unofficial).",
            "For long passwords, tap use phone or computer browser on home Wi-Fi (passwords are never saved on the Kindle, and the engine never force-uploads over the server)."
          ],
          needLabel: "What to download",
          needValue: "kindleanki.koplugin.zip<br>kindle-anki-engine.zip",
          offlineLabel: "Offline & safeguards",
          offlineValue: "Whole decks offline; never stores password or overwrites server collection",
          primaryText: "Read standalone engine guide",
          primaryHref: "https://github.com/yizhixiaoheigou/kindle-anki/blob/main/docs/USER_GUIDE.md#sync-without-anki-elsewhere",
          secondaryText: "Open GitHub Releases",
          secondaryHref: RELEASE_URL
        }
      }
    }
  };

  var params = new URLSearchParams(location.search);
  var initialLang = params.get("lang");
  var lang = (initialLang === "en" || initialLang === "zh")
    ? initialLang
    : (/^zh/i.test(navigator.language || "") ? "zh" : "en");

  var activeWay = "desktop";
  var demo = {
    index: 0,
    revealed: false,
    picked: null,
    aiOpen: false,
    aiStep: 1,
    history: []
  };

  function $(id) { return document.getElementById(id); }

  function t() { return COPY[lang]; }

  function applyLanguage() {
    var dict = t();
    document.documentElement.lang = lang === "zh" ? "zh-CN" : "en";
    document.title = dict.page_title;
    $("lang-switch").textContent = dict.lang_btn;

    document.querySelectorAll("[data-i18n]").forEach(function (el) {
      var key = el.getAttribute("data-i18n");
      if (dict[key] != null) el.innerHTML = dict[key];
    });

    // Update screenshots & locale-specific links
    var pfx = lang === "zh" ? "zh" : "en";
    $("shot-library").src = "assets/" + pfx + "-library.png";
    $("shot-answer").src = "assets/" + pfx + "-choice-answer.png";
    $("shot-phone-import").src = "assets/" + pfx + "-page-import.png";
    $("shot-phone-anki").src = "assets/" + pfx + "-page-anki.png";

    var convHref = "converter.html?lang=" + lang;
    ["nav-converter", "hero-converter", "converter-cta", "foot-converter"].forEach(function (id) {
      var el = $(id);
      if (el) el.href = convHref;
    });

    var suffix = lang === "zh" ? ".zh_CN.md" : ".md";
    var baseBlob = "https://github.com/" + REPO + "/blob/main/";
    $("ai-doc-link").href = baseBlob + "docs/SETUP_WITH_AI" + suffix;
    $("foot-guide").href = baseBlob + "docs/USER_GUIDE" + suffix;
    $("foot-security").href = baseBlob + "SECURITY" + suffix;
    $("foot-changelog").href = baseBlob + "CHANGELOG" + suffix;

    $("ai-prompt-text").textContent = dict.ai_prompt;
    $("copy-ai-prompt").classList.remove("copied");
    $("copy-ai-prompt").textContent = dict.ai_copy_btn;

    renderWizard();
    renderManifest();
    renderDownloads();
    renderAiShowcase();
    renderDemo(false);
  }

  function renderAiShowcase() {
    var s = t().ai_showcase;
    var turnsHtml = s.turns.map(function (turn) {
      return '<div class="ai-k-turn">' +
        '<div class="ai-k-q">' + turn.q + '</div>' +
        '<div class="ai-k-a">' + turn.a + '</div>' +
      '</div>';
    }).join("");
    $("ai-showcase-card").innerHTML =
      '<div class="ai-kindle-screen">' +
        '<div class="ai-k-topbar"><strong>' + s.title + '</strong><span>' + s.subtitle + '</span></div>' +
        '<div class="ai-k-context"><b>' + s.ctxLabel + '</b>' + s.ctxText + '</div>' +
        turnsHtml +
        '<div class="ai-k-footer">' +
          '<span class="ai-k-pill dark">' + s.btnAsk + '</span>' +
          '<span class="ai-k-pill">' + s.btnBack + '</span>' +
        '</div>' +
      '</div>' +
      '<div class="ai-kindle-chin"><span></span></div>';
  }

  function size(bytes) {
    return bytes < 1e6 ? Math.max(1, Math.round(bytes / 1e3)) + " KB" : (bytes / 1e6).toFixed(1) + " MB";
  }

  // With the files on this site, GitHub is the second choice.
  function renderDownloads() {
    if (!HERE) return;
    var dict = t();
    $("dl-sub").textContent = dict.dl_sub_here;
    var plugin = $("dl-plugin-btn");
    plugin.hidden = false;
    plugin.href = "download/" + HERE.plugin.name;
    plugin.textContent = dict.dl_plugin_btn;
    $("dl-releases-btn").className = "btn btn-secondary";
    $("hero-download").href = "#download";
    $("hero-download").removeAttribute("target");
    $("release-version").textContent = "v" + HERE.plugin.version;
    $("release-version").hidden = false;
  }

  function fileLink(f) {
    if (!HERE) return '<span class="file-name">' + f.file + '</span>';
    var dict = t();
    var here = HERE[f.key];
    if (!here) return '<span class="file-none">' + dict.dl_none + '</span>';
    return '<a class="file-get" href="download/' + here.name + '" download="' + here.name + '" aria-label="' + dict.dl_get + " " + f.title + '">' +
      '<b>' + dict.dl_get + '</b><span>v' + here.version + '</span><span>' + size(here.size) + '</span></a>';
  }

  function renderManifest() {
    var dict = t();
    $("file-manifest").innerHTML = dict.files.map(function (f) {
      var tagCls = "file-tag" + (f.tagClass ? " " + f.tagClass : "");
      return '<div class="file-row">' +
        '<dt>' + f.title + '<span class="' + tagCls + '">' + f.tag + '</span></dt>' +
        fileLink(f) +
        '<dd>' + f.desc + '</dd>' +
      '</div>';
    }).join("");
  }

  function renderWizard() {
    var dict = t();
    var item = dict.ways[activeWay];
    var toFiles = HERE && item.primaryHref === RELEASE_URL;
    var primaryHref = toFiles ? "#download" : item.primaryHref;
    var primaryText = toFiles ? dict.dl_go : item.primaryText;
    document.querySelectorAll(".wizard-tab").forEach(function (btn) {
      var on = btn.getAttribute("data-way") === activeWay;
      btn.classList.toggle("active", on);
      btn.setAttribute("aria-selected", on ? "true" : "false");
    });

    var stepsHtml = item.steps.map(function (s) { return "<li>" + s + "</li>"; }).join("");
    var isExternal1 = /^https?:/.test(primaryHref);
    var isExternal2 = /^https?:/.test(item.secondaryHref);
    var badgeClass = "wiz-badge" + (item.badgeKind === "muted" ? " muted" : item.badgeKind === "warn" ? " warn" : "");
    var riskHtml = item.riskTitle
      ? '<div class="wiz-risk-box"><strong>' + item.riskTitle + '</strong><p>' + item.riskBody + '</p></div>'
      : "";

    $("wizard-panel").innerHTML =
      '<div>' +
        '<div class="wiz-head">' +
          '<h3>' + item.title + '</h3>' +
          '<span class="' + badgeClass + '">' + item.badge + '</span>' +
        '</div>' +
        riskHtml +
        '<p class="wiz-summary">' + item.summary + '</p>' +
        '<ol class="wiz-steps">' + stepsHtml + '</ol>' +
      '</div>' +
      '<aside class="wiz-aside">' +
        '<div class="wiz-meta-row"><span>' + item.needLabel + '</span><code>' + item.needValue + '</code></div>' +
        '<div class="wiz-meta-row"><span>' + item.offlineLabel + '</span><strong>' + item.offlineValue + '</strong></div>' +
        '<div class="wiz-aside-actions">' +
          '<a class="btn btn-primary" href="' + primaryHref + '"' +
            (isExternal1 ? ' target="_blank" rel="noopener noreferrer"' : '') + '>' + primaryText + '</a>' +
          '<a class="btn btn-secondary" href="' + item.secondaryHref + '"' +
            (isExternal2 ? ' target="_blank" rel="noopener noreferrer"' : '') + '>' + item.secondaryText + '</a>' +
        '</div>' +
      '</aside>';
  }

  function triggerEinkRefresh() {
    var screen = $("kindle-demo");
    screen.classList.remove("eink-flash");
    void screen.offsetWidth;
    screen.classList.add("eink-flash");
  }

  function renderDemo(withFlash) {
    var dict = t();
    var cards = dict.cards;
    var screen = $("kindle-demo");
    var letters = ["A", "B", "C", "D"];

    if (demo.index >= cards.length) {
      var counts = { again: 0, hard: 0, good: 0, easy: 0 };
      demo.history.forEach(function (h) { if (counts[h.rating] != null) counts[h.rating] += 1; });
      var statsHtml = dict.ratings.map(function (r) {
        return '<div class="k-stat"><strong>' + counts[r.key] + '</strong><span>' + r.label + '</span></div>';
      }).join("");
      screen.innerHTML =
        '<div class="k-top"><span class="k-deck">Kindle Anki</span><span class="k-count">' + cards.length + ' / ' + cards.length + '</span></div>' +
        '<div class="k-progress"><i style="width:100%"></i></div>' +
        '<div class="k-done">' +
          '<h4>' + dict.demo_done_title + '</h4>' +
          '<p>' + dict.demo_done_sub + '</p>' +
          '<div class="k-summary-grid">' + statsHtml + '</div>' +
          '<button type="button" class="k-show-btn" id="demo-restart">' + dict.demo_restart + '</button>' +
          '<div class="k-foot-links"><button type="button" class="k-text-btn" id="demo-undo">' + dict.demo_undo + '</button><span></span></div>' +
        '</div>';
      $("demo-restart").addEventListener("click", function () {
        demo = { index: 0, revealed: false, picked: null, aiOpen: false, aiStep: 1, history: [] };
        renderDemo(true);
      });
      $("demo-undo").addEventListener("click", undoDemo);
      if (withFlash) triggerEinkRefresh();
      return;
    }

    var card = cards[demo.index];
    // Accurate fraction: 1/3 -> 33.3%, 2/3 -> 66.7%, 3/3 -> 100%
    var pct = ((demo.index + 1) / cards.length) * 100;
    var head =
      '<div class="k-top"><span class="k-deck">' + card.deck + '</span><span class="k-count">' + (demo.index + 1) + ' / ' + cards.length + '</span></div>' +
      '<div class="k-progress"><i style="width:' + pct.toFixed(2) + '%"></i></div>';

    if (demo.aiOpen) {
      var turns = (card.ai || []).slice(0, demo.aiStep);
      var threadHtml = turns.map(function (turn) {
        return '<div class="k-ai-msg user">' + turn.q + '</div>' +
          '<div class="k-ai-msg bot">' + turn.a + '</div>';
      }).join("");
      var hasMore = demo.aiStep < (card.ai || []).length;
      screen.innerHTML = head +
        '<div class="k-ai-head"><strong>' + dict.demo_ai_btn + '</strong><span>' + dict.demo_ai_sub + '</span></div>' +
        '<div class="k-ai-thread">' + threadHtml + '</div>' +
        '<div class="k-ai-actions">' +
          (hasMore ? '<button type="button" class="k-ai-btn solid" id="demo-ai-more">' + dict.demo_ai_followup + '</button>' : '') +
          '<button type="button" class="k-ai-btn' + (hasMore ? '' : ' solid') + '" id="demo-ai-back">' + dict.demo_ai_back + '</button>' +
        '</div>';
      if (withFlash) triggerEinkRefresh();
      var moreBtn = $("demo-ai-more");
      if (moreBtn) {
        moreBtn.addEventListener("click", function () {
          demo.aiStep += 1;
          renderDemo(true);
        });
      }
      $("demo-ai-back").addEventListener("click", function () {
        demo.aiOpen = false;
        renderDemo(true);
      });
      return;
    }

    var body = "";
    var bottom = "";

    if (!demo.revealed) {
      if (card.type === "choice") {
        var optsHtml = card.options.map(function (opt, idx) {
          return '<li><button type="button" class="k-opt-btn" data-opt="' + idx + '">' +
            '<span class="k-opt-letter">' + letters[idx] + '</span><span>' + opt + '</span></button></li>';
        }).join("");
        body = '<p class="k-question">' + card.question + '</p><ul class="k-options">' + optsHtml + '</ul>';
        bottom =
          '<div class="k-bottom">' +
            '<div class="k-foot-links">' +
              '<button type="button" class="k-text-btn" id="demo-reveal">' + dict.demo_show_answer + '</button>' +
              '<button type="button" class="k-text-btn k-ai-trigger" id="demo-ai-open">' + dict.demo_ai_btn + '</button>' +
            '</div>' +
          '</div>';
      } else if (card.type === "cloze") {
        body = '<p class="k-question">' + card.before + '<span class="k-cloze-blank">[…]</span>' + card.after + '</p>';
        bottom =
          '<div class="k-bottom">' +
            '<button type="button" class="k-show-btn" id="demo-reveal">' + dict.demo_reveal + '</button>' +
            '<div class="k-foot-links">' +
              '<button type="button" class="k-text-btn k-ai-trigger" id="demo-ai-open">' + dict.demo_ai_btn + '</button>' +
              '<button type="button" class="k-text-btn" id="demo-undo"' + (demo.history.length ? '' : ' disabled') + '>' + dict.demo_undo + '</button>' +
            '</div>' +
          '</div>';
      } else {
        body = '<p class="k-question" style="font-size:34px;margin-top:34px;">' + card.question + '</p>';
        bottom =
          '<div class="k-bottom">' +
            '<button type="button" class="k-show-btn" id="demo-reveal">' + dict.demo_reveal + '</button>' +
            '<div class="k-foot-links">' +
              '<button type="button" class="k-text-btn k-ai-trigger" id="demo-ai-open">' + dict.demo_ai_btn + '</button>' +
              '<button type="button" class="k-text-btn" id="demo-undo"' + (demo.history.length ? '' : ' disabled') + '>' + dict.demo_undo + '</button>' +
            '</div>' +
          '</div>';
      }
    } else {
      var suggestedKey = "good";
      if (card.type === "choice") {
        var wasRight = demo.picked === card.correct;
        suggestedKey = wasRight ? "good" : "again";
        var verdictLine = demo.picked === null
          ? '<strong>' + dict.demo_should_be + letters[card.correct] + '</strong>'
          : (wasRight
            ? '<strong>' + dict.demo_right + '</strong>'
            : '<strong>' + dict.demo_wrong + '</strong><span>' + dict.demo_should_be + letters[card.correct] + '</span>');
        var listHtml = card.options.map(function (opt, idx) {
          var cls = "k-opt-static";
          var tag = "";
          if (idx === card.correct) {
            cls += " is-right";
            tag = '<span class="k-opt-tag">' + dict.demo_tag_right + '</span>';
          } else if (idx === demo.picked) {
            cls += " is-wrong";
            tag = '<span class="k-opt-tag">' + dict.demo_tag_yours + '</span>';
          }
          return '<div class="' + cls + '"><span class="k-opt-letter">' + letters[idx] + '</span><span>' + opt + '</span>' + tag + '</div>';
        }).join("");
        body =
          '<div class="k-verdict">' + verdictLine + '</div>' +
          '<p class="k-question compact">' + card.question + '</p>' +
          listHtml +
          '<div class="k-rule"></div>' +
          '<p class="k-explain">' + card.explain + '</p>';
      } else if (card.type === "cloze") {
        body =
          '<p class="k-question">' + card.before + '<span class="k-cloze-reveal">' + card.answer + '</span>' + card.after + '</p>' +
          '<div class="k-rule"></div>' +
          '<p class="k-explain">' + card.explain + '</p>';
      } else {
        body =
          '<p class="k-question compact" style="font-size:24px;color:#141413;font-weight:700;">' + card.question + '</p>' +
          '<div class="k-rule"></div>' +
          '<p class="k-explain">' + card.explain + '</p>';
      }

      var ratingsHtml = dict.ratings.map(function (r) {
        var cls = "k-rate" + (r.key === suggestedKey ? " suggested" : "");
        return '<button type="button" class="' + cls + '" data-rate="' + r.key + '"><strong>' + r.label + '</strong><span>' + r.interval + '</span></button>';
      }).join("");
      bottom =
        '<div class="k-bottom">' +
          '<div class="k-ratings">' + ratingsHtml + '</div>' +
          '<div class="k-foot-links">' +
            '<button type="button" class="k-text-btn k-ai-trigger" id="demo-ai-open">' + dict.demo_ai_btn + '</button>' +
            '<button type="button" class="k-text-btn" id="demo-undo"' + (demo.history.length ? '' : ' disabled') + '>' + dict.demo_undo + '</button>' +
            '<button type="button" class="k-text-btn" id="demo-skip">' + dict.demo_skip + '</button>' +
          '</div>' +
        '</div>';
    }

    screen.innerHTML = head + body + bottom;
    if (withFlash) triggerEinkRefresh();

    var aiOpenBtn = $("demo-ai-open");
    if (aiOpenBtn) {
      aiOpenBtn.addEventListener("click", function () {
        demo.aiOpen = true;
        demo.aiStep = 1;
        renderDemo(true);
      });
    }
    screen.querySelectorAll(".k-opt-btn").forEach(function (btn) {
      btn.addEventListener("click", function () {
        demo.picked = Number(btn.getAttribute("data-opt"));
        demo.revealed = true;
        renderDemo(true);
      });
    });
    var revealBtn = $("demo-reveal");
    if (revealBtn) {
      revealBtn.addEventListener("click", function () {
        demo.picked = null;
        demo.revealed = true;
        renderDemo(true);
      });
    }
    screen.querySelectorAll(".k-rate").forEach(function (btn) {
      btn.addEventListener("click", function () {
        demo.history.push({ index: demo.index, picked: demo.picked, rating: btn.getAttribute("data-rate") });
        demo.index += 1;
        demo.revealed = false;
        demo.picked = null;
        demo.aiOpen = false;
        demo.aiStep = 1;
        renderDemo(true);
      });
    });
    var skipBtn = $("demo-skip");
    if (skipBtn) {
      skipBtn.addEventListener("click", function () {
        demo.history.push({ index: demo.index, picked: null, rating: "skip" });
        demo.index += 1;
        demo.revealed = false;
        demo.picked = null;
        demo.aiOpen = false;
        demo.aiStep = 1;
        renderDemo(true);
      });
    }
    var undoBtn = $("demo-undo");
    if (undoBtn) undoBtn.addEventListener("click", undoDemo);
  }

  function undoDemo() {
    if (!demo.history.length) return;
    var prev = demo.history.pop();
    demo.index = prev.index;
    demo.picked = prev.picked;
    demo.revealed = true;
    demo.aiOpen = false;
    demo.aiStep = 1;
    renderDemo(true);
  }

  // Wire up global controls
  $("lang-switch").addEventListener("click", function () {
    lang = lang === "zh" ? "en" : "zh";
    if (window.history && history.replaceState) {
      history.replaceState(null, "", "?lang=" + lang + location.hash);
    }
    applyLanguage();
  });

  $("wizard-tabs").addEventListener("click", function (event) {
    var btn = event.target.closest(".wizard-tab");
    if (!btn) return;
    activeWay = btn.getAttribute("data-way");
    renderWizard();
  });

  $("copy-ai-prompt").addEventListener("click", function () {
    var dict = t();
    var text = dict.ai_prompt;
    var btn = $("copy-ai-prompt");
    function done() {
      btn.classList.add("copied");
      btn.textContent = dict.ai_copied_btn;
      setTimeout(function () {
        btn.classList.remove("copied");
        btn.textContent = dict.ai_copy_btn;
      }, 2400);
    }
    if (navigator.clipboard && navigator.clipboard.writeText) {
      navigator.clipboard.writeText(text).then(done).catch(fallbackCopy);
    } else {
      fallbackCopy();
    }
    function fallbackCopy() {
      var ta = document.createElement("textarea");
      ta.value = text;
      ta.style.position = "fixed";
      ta.style.opacity = "0";
      document.body.appendChild(ta);
      ta.select();
      try { document.execCommand("copy"); } catch (e) {}
      document.body.removeChild(ta);
      done();
    }
  });

  // Counts a tapped download: only the file's name is sent (_worker.js).
  document.addEventListener("click", function (event) {
    var link = event.target.closest && event.target.closest('a[href^="download/"]');
    if (link && navigator.sendBeacon) navigator.sendBeacon("/count", link.getAttribute("href").slice("download/".length));
  });

  // Fetch latest GitHub Release tag quietly so download CTA stays current.
  if (!HERE && typeof fetch === "function" && location.protocol !== "file:") {
    fetch(API_RELEASE, { headers: { Accept: "application/vnd.github+json" } })
      .then(function (r) { return r.ok ? r.json() : null; })
      .then(function (data) {
        if (!data || !data.tag_name) return;
        var pill = $("release-version");
        pill.textContent = data.tag_name;
        pill.hidden = false;
        if (data.html_url) {
          $("hero-download").href = data.html_url;
          $("dl-releases-btn").href = data.html_url;
        }
      })
      .catch(function () {});
  }

  applyLanguage();
})();
