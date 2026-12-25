<p align="right">
  <strong>简体中文</strong> · <a href="CLAUDE.md">English</a>
</p>

# CLAUDE.md

本文件为 Claude Code（claude.ai/code）在本仓库工作提供指引。

产品边界、红线与文档规则在 [`AGENTS.md`](./AGENTS.md) / [`AGENTS.zh_CN.md`](./AGENTS.zh_CN.md)，请先读。本文件只补充命令与架构。

## 当前状态

哪些已发布、已合并、已安装、已试过，以及下一步做什么，见 [`docs/HANDOFF.md`](docs/HANDOFF.md)（英文）；来龙去脉见 [`docs/PROJECT_HISTORY.md`](docs/PROJECT_HISTORY.md)。先知道两件事：`origin` 是维护者私有的 Gitea，不是 GitHub；与 Anki 同步的全部内容都比公开的 0.2.0 新。

## 命令

```bash
# 全部主机测试（与 CI 相同，CI 跑 Python 3.11–3.13）
python3 -m unittest discover -s tests -p 'test_kindle_*.py'

# 单个文件 / 单个测试
python3 -m unittest tests.test_kindle_schedule_lua
python3 -m unittest tests.test_kindle_cards.KindlePackTests.test_round_trip_and_rebuild_deck_card_ids

# Python 转换器（标准库 + Tk；从源码运行，不再作为应用发布）
python3 tools/kindle_import_app.py
python3 tools/kindle_anki_importer.py --help   # 命令行转换器

# 发布的电脑转换器：把 web/ 做成一个离线 HTML 文件
python3 packaging/build_standalone_html.py dist/release/Kindle-Anki-converter.html
./packaging/make_release_zips.sh 0.3.1          # 插件 zip、这个 HTML 和 Anki 插件写到 dist/release/
python3 scripts/assemble-site.py 0.3.1          # 官网（site/）加上这些文件，拼到 dist/site/，可直接上传
python3 packaging/build_anki_addon.py kindle-anki-sync.ankiaddon   # 只生成 Anki 插件

# 安卓应用（JDK 17 或更新，ANDROID_HOME 里要有 platform 36）
cd android && ./gradlew testDebugUnitTest lintDebug assembleDebug

# Kindle 上的同步引擎（需要 rustup、zig、protoc，见脚本）
scripts/build-kindle-engine.sh kindle    # → dist/kindle-anki-engine-kindle
scripts/build-kindle-engine.sh linux && KINDLE_ANKI_ENGINE=$PWD/dist/kindle-anki-engine-linux python3 -m unittest tests.test_kindle_engine

# 通过 Wi-Fi 把插件装到 Kindle（走 KOReader 自带的 SSH 服务，密钥登录）
scripts/kindle-deploy.sh <kindle-ip>              # 装完在 KOReader 里 退出 → 重启 KOReader
scripts/kindle-deploy.sh <kindle-ip> --crash-log  # 查看 koreader/crash.log 末尾
scripts/kindle-deploy.sh <kindle-ip> --rollback   # 恢复上一次安装的版本
scripts/kindle-deploy.sh <kindle-ip> --enable-restart  # 每台 Kindle 执行一次：之后每次安装都会自动重启 KOReader
```

- 部署脚本要求 Kindle 的 `koreader/settings/SSH/authorized_keys` 里有你的公钥，并且 KOReader 的 SSH 服务器在运行（工具 → 更多工具 → SSH 服务器，勾选「随 KOReader 启动 SSH 服务器」）。替换后会逐个文件核对 MD5。远程重启只在有 `/mnt/us/kindle-anki/dev-remote-restart` 标记文件的 Kindle 上生效（`--enable-restart` 创建）；脚本创建 `/tmp/kindle-anki-restart` 后，插件走 KOReader 菜单自己的重启流程，会先保存设置和学习进度。
- UI 测试在模块顶层 import `tkinter`，要用带 Tcl/Tk 的 Python。
- `test_kindle_web_converter.py` 需要 `node`，各个 `test_kindle_*_lua.py` 需要 `lua`/`luajit`（Web 服务那个还需要 luasocket）。缺少对应工具时会**静默跳过**，所以没有这些工具时全绿，并不代表浏览器转换器和插件的 Lua 代码已被覆盖。设置 `KINDLE_ANKI_REQUIRE_TOOLS=1` 可让缺工具直接失败；CI 已设置该变量，并安装 Lua 5.4、luasocket 和 node。
- `test_kindle_anki_addon.py` 需要 `anki` 包（装在单独的虚拟环境里，不要装进系统 Python），缺了会跳过，CI 里也是：`KINDLE_ANKI_REQUIRE_TOOLS` 不管它，要用 `KINDLE_ANKI_REQUIRE_ANKI=1`。
- 维护者的 Linux VM 没有 `tkinter` 和 `lua`。全量测试请在 Mac 上跑：`mac-run python3 -m unittest discover -s tests -p 'test_kindle_*.py'`。Mac 上有 Tk、`lua`、`node`，不会有跳过。
- 如果存在 `tools/anki_importer.py` 或 `tools/folo_*.py`，CI 会直接失败。
- `requirements-dev.txt`（PyInstaller、Pillow）只用于打包，构建步骤见 `packaging/README.md`。`.venv`/`.venv-x86_64` 是 macOS 构建用的虚拟环境。

## 架构

项目分六部分，前三部分共用同一份契约——**包格式**（`docs/PACK_FORMAT.md`）：`name.kindle-anki.json` 加同名 `name.kindle-anki.media/`，打包成 `name.kindle-anki.zip`。

1. **Python 转换器（`tools/`，Python 标准库）。** `kindle_apkg.py` 读取 `.apkg` 里的 SQLite 集合，旧格式和 Anki 默认的新格式都能读（zstd 由自己写的 `kindle_zstd.py` 解压）。`kindle_math.py` 在读取卡片文字之前，把 LaTeX 公式换成普通字符的 HTML。`kindle_anki_importer.py` 把笔记映射成卡片：Basic 类笔记变成 `short_answer`，带 `||` 选项字段的笔记变成 `choice`，填空笔记（模型 `type` 为 1）按填空编号各变成一张 `short_answer`；它还提供驱动字段映射的 `inspect_apkg`。`kindle_cards.py` 定义标准包结构（`FORMAT_NAME = "kindle-anki"`）。`kindle_bundle.py` 写出 JSON、媒体目录和 zip，并去掉 `ai.api_key`。`kindle_import_app.py` 是 Tk 窗口，视觉常量在 `kindle_import_ui.py`；它还运行 `kindle_pack_server.py`（插件拉取用的 `:8766` 局域网服务），并负责 4 位配对码的 AI 设置配对。测试模块把 `tools/` 加进 `sys.path`，直接按模块名导入。

2. **浏览器转换器（`plugin/kindleanki.koplugin/web/*.js`）。** 这是 Python 流水线的 JS 移植，由插件提供页面，在手机或电脑浏览器里运行，然后上传成品包。`packaging/build_standalone_html.py` 还会把它内联成一个离线 HTML 文件，即发布的电脑转换器；此时 `KINDLE_ANKI_STANDALONE`（或 `file://` 地址）让 `app.js` 跳过所有 `/api` 调用，只下载 zip。网页用中文写，`web/lang.js` 里是每句话的英文；新加文字两边都要有（有测试核对）。语言由 Kindle 决定，离线文件则看浏览器。`test_kindle_web_converter.py` 用同一个合成 `.apkg` 同时跑两套转换器，要求包字段、zip 布局和 inspect 报告完全一致。**改转换逻辑时，Python 和 JS 必须同步修改。**

3. **KOReader 插件（`plugin/kindleanki.koplugin/`，Lua，AGPL）。**
   - `main.lua`：菜单（工具 → Kindle Anki）、两类卡片的复习界面、三种导入方式（USB、从 `:8766` 拉取、浏览器页面）和 AI 设置。
   - `screens.lua`：画插件自己的全屏页面，`Card` 是卡片，`Page` 是牌组列表、卡包里的牌组和一轮结束。上面放什么由 `main.lua` 决定；供选择的长列表和小窗口仍用 KOReader 自带的。
   - `store.lua`：包和学习进度存放在 `/mnt/us/kindle-anki/{packs,ai}`，同时兼容读取旧的 `/mnt/us/folo-anki/`。
   - `schedule.lua`：自己写的 FSRS-6，用 Anki 的默认参数，按整天计算。Again 在本轮末尾再出一次，换一轮则 10 分钟后到期。公式在 `fsrs.lua`，和同步来的牌组共用。`run_schedule.lua` 拿从 Anki 录下的作答结果对照。
   - `ai.lua`：直接请求 AI 服务商，历史条数有上限，卡片图片以 base64 发送。支持 OpenAI 和 Anthropic 两种格式，由设置里的地址决定用哪种；也负责取模型列表。`aisettings.lua` 是 Kindle 上的设置画面和网页「AI」页背后的逻辑，`aiproviders.lua` 是服务商和地址。
   - `webserver.lua`：无认证的 `:8767` 服务，提供 `web/` 静态页面以及 `/api/info`、`/api/packs`（GET/POST/DELETE）、`/api/ai-settings`、`/api/anki`；后两个要配对码。
   - `updater.lua`：查找、核对、安装新版（菜单在 `updatescreen.lua`）。来源有官网、GitHub 加速节点、GitHub，或用户自己给的 zip（也可走 `POST /api/update`）。没有发布密钥签名的一律不装：`signature.lua` 核对，`updatekey.lua` 是公钥，`packaging/sign_release.py` 签名。这一关不能放松：加速节点是陌生人开的，KOReader 也不核对 HTTPS 证书。
   - `ankipage.lua`：回应网页的「Anki 同步」一栏。它调用的就是 `main.lua` 里点按钮时用的那些函数，只是多传一个 `page` 对象来接收进展；改同步界面时，两条路都要保持可用。
   - `choosefile.lua` 是 KOReader 的文件选择窗口，点一下就能选中；要选文件就用它，不要直接用 `PathChooser`。
   - `ninekey.lua` 把数字键变成中文词，`ninekeyboard.lua` 是我们自己的输入框下面的九键键盘（通过 `inputtext_class` 接入，不改动 KOReader）。它直接在 `ninekey/words.txt` 的文本里查找；这个文件由 `packaging/build_ninekey_words.py` 生成。
   - `i18n.lua`：内置的 zh_CN 翻译表。

   插件从不解析 `.apkg`，只接收成品包。

4. **Anki 同步（`anki-addon/kindle_anki_sync/`，Python，AGPL；以及插件里的 `ankisync.lua`）。** 契约是 `docs/SYNC_PROTOCOL.md`。
   - 只有 `engine.py` 和 `wholedeck.py` 接触 Anki 数据。`wholedeck.py` 读出每张卡的状态和牌组选项，给自己排期的设备用；`engine.py` 负责生成卡片（复用 `kindle_anki_importer.py` 的 `convert_card`）、用 Anki 自己的排期登记成绩、记录成绩 uid。
   - `service.py` 决定一次同步的先后顺序，`server.py` 是带配对的 `:8768` HTTP 服务，`gui.py` 是 Anki 里的菜单和窗口。只有 `gui.py` 引用 `aqt`。
   - `anki-server/` 是给 NAS 用的容器，里面是官方桌面版 Anki 加这个插件。根目录的 `.dockerignore` 列出构建时能看到的文件：插件要用 `tools/` 里的新文件不用改它，要用别处的文件就得加进去。
   - `ankisync.lua`：在 `/mnt/us/kindle-anki/sync` 下保存牌组和 `outbox.jsonl`；Anki 答复过的成绩才会从 outbox 删除。从 Anki 插件取来的是整副牌组（`all-<id>.json`），从手机应用只取后几天的卡（`deck-<id>.json`），两种都要能用。
   - 整副牌组：`ankischedule.lua` 算一张卡四个按钮的结果（FSRS 和 SM-2）；`ankideck.lua` 挑出今天的卡（额度、同一条笔记的卡、顺序），并把 outbox 重放到上次同步的状态上；`cardstore.lua` 存卡片文字。以 Anki 的结果为准，每次同步都用它替换。`run_anki_schedule.lua` 对照从 Anki 录下的作答和每日出卡，`run_anki_whole.lua` 直接连真实的插件跑。

5. **安卓应用（`android/`，Java，没有第三方库，AGPL）。** 用手机里的 AnkiDroid 提供同一套协议，走它公开的接口。
   - `Sync.java` 对应 `engine.py`；只有 `AnkiDroid.java` 知道 AnkiDroid 的接口。AnkiDroid 的各种怪脾气记在 `android/README.zh_CN.md`。
   - 它没有自己的转换规则：编译时从 KOReader 插件复制 `web/convert.js`，在不显示的 WebView 里运行。安卓 7 上它可能是 Chrome 52，所以 `convert.js` 里不要用更新的语法。`test_kindle_anki_addon.py` 里的 `AndroidCardsTests` 要求卡片和 Anki 插件生成的一致。
   - **改协议或登记成绩的规则时，Anki 插件和安卓应用必须一起改。**

6. **同步引擎（`kindle-engine/`，Rust，AGPL）。** 在 Kindle 上运行的程序，给别处没有 Anki 的人用：里面是 Anki 官方的 Rust 库，未经修改、版本固定在 `Cargo.toml`，在 `127.0.0.1:8769` 上提供同一套协议。`ankiengine.lua` 在同步时启动它、用完关掉；`ankisync.lua` 分不出它和 Anki 插件。
   - `engine.rs` 对应 `engine.py`，`whole.rs` 对应 `wholedeck.py`，`service.rs` 对应 `service.py`。卡片由 `web/convert.js` 和安卓应用的 `cards.js` 在 QuickJS 里转换。`calls.rs` 按编号调用 Anki：换版本时要核对编号（有测试会查）。
   - `tests/test_kindle_engine.py` 让它连 Anki 自带的同步服务器，要求结果和 Anki 插件完全一样。需要 `KINDLE_ANKI_ENGINE=<linux 版>`，没有就跳过。
   - 关于 AnkiWeb 的规矩在 `AGENTS.zh_CN.md`。设计见 `kindle-engine/README.zh_CN.md`。
   - **协议或登记规则的改动，Anki 插件、安卓应用和 `kindle-engine/` 三处都要改。**

插件测试大多是**静态契约检查**：`test_kindle_plugin.py` 断言 Lua 源码里出现特定字符串和写法。改 UI 文案、i18n 键或代码写法时，要有意识地同步更新这些断言。Lua 运行时覆盖来自 `tests/lua_harness/` 下的测试脚本（Web 服务、卡片界面与导航、卡包校验与统计、zip 防护、学习日、AI 请求），它们打桩 KOReader 模块，由各个 `test_kindle_*_lua.py` 驱动。
