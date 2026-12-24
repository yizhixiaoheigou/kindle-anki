<p align="right">
  <strong>简体中文</strong> · <a href="README.md">English</a>
</p>

[![Host tests](https://github.com/yizhixiaoheigou/kindle-anki/actions/workflows/ci.yml/badge.svg)](https://github.com/yizhixiaoheigou/kindle-anki/actions/workflows/ci.yml)

# Kindle Anki

在越狱 Kindle 的 KOReader 里刷 Anki `.apkg`（简答、选择、填空，含图片）。用手机扫 Kindle 上的
二维码，在打开的网页里选 `.apkg`，转换好的卡包直接落到 Kindle。导入的卡包进度只留在 Kindle。

已经在用 Anki 或 AnkiDroid？Kindle 可以直接刷你自己的牌组，并把成绩交回去
（见[与自己的 Anki 同步](#与自己的-anki-同步)）。

**不是官方 Anki。只有你自己选择时才会直接连接 AnkiWeb。不是亚马逊产品。不是 KOReader 官方插件。**

## 截图

Kindle 在手机上打开的网页：选字段、看 Kindle 预览、发送。「AI」页默认填好 DeepSeek。

<p align="center">
  <img src="screenshots/web-import.jpg" width="32%" alt="网页：选正面和背面字段，下方是 Kindle 预览">
  <img src="screenshots/web-ai.jpg" width="32%" alt="网页：AI 设置，已预填 DeepSeek">
</p>

Kindle 上的效果（照片是旧版学习界面）：

<p align="center">
  <img src="screenshots/kindle-study.jpg" width="32%" alt="在 Kindle 上刷古诗卡">
  <img src="screenshots/kindle-ai.jpg" width="32%" alt="Kindle 上的 AI 解析">
</p>

## 给谁用

- 已越狱、装着 [KOReader](https://github.com/koreader/koreader)（开源的 Kindle 阅读系统）的 Kindle。
- 手里已有 `.apkg` 卡包——用电脑版 [Anki](https://apps.ankiweb.net/) 的「导出」功能生成（含选择题、填空题和图片）。

本工具不包含、也不提供任何越狱方法；是否越狱由你自行决定并自担风险。

## 需要什么

- 越狱 Kindle + KOReader。v2026.07 及以上版本在卡片里直接显示图片；更早的版本
  以纯文本显示卡片，图片用「查看图片」按钮打开。
- 一部带浏览器的手机或电脑，不用装任何东西。
- Kindle 和手机连同一个**家里的** Wi-Fi；没有 Wi-Fi 时，用 USB 线加离线转换器（见下）。

## 安装插件

> 看不懂教程?把 [SETUP_WITH_AI.zh_CN.md](docs/SETUP_WITH_AI.zh_CN.md) 发给任意 AI 助手,
> 再用 USB 线把 Kindle 连上电脑,它带你装完。

解压后应有文件夹 `kindleanki.koplugin/`。拷到
`/mnt/us/koreader/plugins/kindleanki.koplugin/`。若从 `foloanki.koplugin` 升级，
删掉旧文件夹。弹出 Kindle。**完全退出 KOReader 再打开。** 插件在 **工具 → Kindle Anki**。

细节：[docs/USER_GUIDE.zh_CN.md](docs/USER_GUIDE.zh_CN.md)。旧路径：
[docs/MIGRATION.zh_CN.md](docs/MIGRATION.zh_CN.md)。

## 导入卡包

**工具 → Kindle Anki → 导入卡包** 里有三种方式：

- **用手机或电脑浏览器（推荐）。** Kindle 显示二维码和地址（`http://<Kindle IP>:8767`）。
  用手机相机扫码，选 `.apkg`，在字段右边点「正面 / 背面」，下方的 Kindle 预览会显示第一条
  笔记的效果，然后点「发送到 Kindle」。转换在浏览器里完成，Kindle 自己从不解包 Anki
  文件。用微信等 App 扫码时，网页会提示怎么换到手机浏览器。网页的「卡包」页可以查看和
  删除 Kindle 上的卡包。
- **Kindle 里已有的卡包文件。** 用 USB 把 `.kindle-anki.zip` 拷进 Kindle 再选它。没有 Wi-Fi
  时用下面的离线转换器生成 zip。
- **从电脑转换器（同一 Wi-Fi）。** 仅供开发者：需要从源码运行 Python 转换器（见下）。窗口
  不要关，在 Kindle 上填窗口里显示的 IP。8766 端口**没有密码**，只建议家里 Wi-Fi。

导入网页 30 分钟无人访问会自动关闭。

### 没有 Wi-Fi：离线转换器

Release 里的 `Kindle-Anki-converter-v<版本>.html` 就是同一个导入网页的离线版。Mac、Windows、
Linux 上双击就在浏览器里打开，不用安装，也不往任何地方发数据。选 `.apkg`、勾字段、点
「转换并下载 .zip」，再用 USB 把 zip 拷进 Kindle。电脑和 Kindle 连同一个 Wi-Fi 时，更省事的
是用电脑浏览器打开 Kindle 上显示的地址，转换完直接发到 Kindle。

开发者仍可从源码运行 Python 转换器：`python3 tools/kindle_import_app.py`（需要带 Tcl/Tk 的
Python 3），或 `desktop/Kindle-Anki-Import.command` / `.bat`。它另外提供 8766 端口给
「从电脑转换器（同一 Wi-Fi）」用。

## 与自己的 Anki 同步

新功能，还没有发布。

最好是家里的 Wi-Fi 上有一台设备放着你的卡片。选一种就行，Kindle 上的操作都一样：

| 你有 | 用什么 |
|---|---|
| 装了 AnkiDroid 的安卓手机 | 手机上装 Kindle Anki 应用：[docs/ANDROID.zh_CN.md](docs/ANDROID.zh_CN.md)。不用开电脑。 |
| Mac、Windows 或 Linux 电脑 | 在 Anki 里装插件，见下 |
| NAS 或其他一直开着的机器 | 用容器运行 Anki：[docs/ANKI_ON_NAS.zh_CN.md](docs/ANKI_ON_NAS.zh_CN.md) |
| 只有 iPhone | 用电脑或 NAS，经 AnkiWeb 中转：iPhone 上的 Anki 不让别的应用接入 |

用电脑时，需要 Anki 25.07.5 或更新版本：

1. 先备份：Anki 里 **文件 → 导出**，格式选 `.colpkg`。再双击 `.ankiaddon` 文件安装，重启 Anki。插件文件用
   `python3 packaging/build_anki_addon.py kindle-anki-sync.ankiaddon` 生成。
2. 在 Anki 里：**工具 → Kindle 同步… → 配对新设备**。
3. 在 Kindle 上：**工具 → Kindle Anki → 与 Anki 同步**，填 Anki 显示的地址和配对码，再选牌组。

第一次同步把这些牌组的卡全部取来。之后可以一直离线刷：Kindle 用和你的 Anki 一样的算法（FSRS 或 SM-2）排期。
再同步时，Anki 按作答日期逐条登记，排期以它为准，并由它自己同步到 AnkiWeb，手机下次同步后就是最新的。
用这种方式，Kindle 接触不到你的 AnkiWeb 账号。细节见
[docs/USER_GUIDE.zh_CN.md](docs/USER_GUIDE.zh_CN.md#5-与自己的-anki-同步)。

### 不靠其他设备上的 Anki

Kindle 也能自己同步：连你自己搭的同步服务器，或者直接登录 AnkiWeb。需要多放一个文件 `kindle-anki-engine`（里面是
Anki 官方的内核）到 Kindle 的 `kindle-anki/engine/` 文件夹，[步骤见这里](docs/USER_GUIDE.zh_CN.md#不靠其他设备上的-anki-同步)。密码很长的话，可以在手机或电脑上打开 Kindle 的网页来粘贴。

> **AnkiWeb 的[条款](https://ankiweb.net/account/terms)不允许这样登录。** 条款里只列了 Anki 电脑版、AnkiMobile、
> AnkiDroid 和 AnkiUniversal。你的账号可能被停用或注销，这个功能也可能随时失效。请留好备份，优先用上面的方式。

## 刷题

**工具 → Kindle Anki → 我的卡包** 列出所有卡包和今天还剩多少张。牌组页显示今天要复习和
要学的新卡，「开始学习」「错题再练」「收藏的卡片」「浏览全部」都带数量。第一次打开时问
每天新卡数（1–999）。卡片上点「显示答案」，答案出现在问题下方；四个评分按钮排成一行，
每个都标着下次出现的时间。答错的卡在本轮末尾再出一次，间隔也不会从头来过；导入的卡包用 FSRS 排期，
和现在的 Anki 是同一种算法。左上角菜单里能调字号，也能「以后别再出这张卡」。
一轮学完显示评分小结，并可以直接重做答错的。菜单里有「Language / 语言」（简体中文 / English）。

## 可选 AI

AI 解析只用 Kindle 上保存的一份设置，卡包里自带的 AI 字段一律不用。在
**工具 → Kindle Anki → AI 设置** 里任选一种方式设置：

- **用手机或电脑浏览器（推荐）。** Kindle 显示二维码和 4 位配对码。扫码打开网页，在「AI」
  页填好接口、模型和 API key，再填配对码保存。接口和模型默认预填 DeepSeek，用 DeepSeek 只需
  粘贴 key。
- **从电脑转换器（同一 Wi-Fi）。** 用从源码运行的 Python 转换器时：先在它的「AI 设置」里
  粘贴好配置，再在 Kindle 上填电脑 IP 和它窗口里的配对码。
- **在 Kindle 上直接填写。**

请求直连 `/v1/chat/completions`；卡片带图时，图片会以 base64 一并发出。思考过程会藏起来，
但不会关掉模型思考。卡包 JSON 从不带密钥。明文 `http://` 的接口会不加密传输 key，建议用
`https://`。

## 和 KAnki / anki.koplugin 的差别

本工具在**手机或电脑浏览器里（或用离线转换网页）转换已有的 `.apkg`**（选择题、填空题 + 图），在 KOReader
里刷。也能直接刷你自己 Anki 里的牌组，再把成绩交回去。

## 开发

```bash
python3 -m unittest discover -s tests -p 'test_kindle_*.py'
```

插件测试需要带 luasocket 的 `lua`，浏览器转换器测试需要 `node`，缺了会跳过。设置
`KINDLE_ANKI_REQUIRE_TOOLS=1` 则改为直接失败（CI 已设置）。`scripts/kindle-deploy.sh <Kindle IP>`
通过 KOReader 的 SSH 服务把插件装到 Kindle，不用插 USB。

## 全部文档

| 想做什么 | 看哪份 |
|---|---|
| 使用 | [使用指南](docs/USER_GUIDE.zh_CN.md) · [让 AI 帮忙安装](docs/SETUP_WITH_AI.zh_CN.md) · [从旧插件迁移](docs/MIGRATION.zh_CN.md) |
| 不开电脑也能同步 | [安卓手机](docs/ANDROID.zh_CN.md) · [NAS](docs/ANKI_ON_NAS.zh_CN.md) |
| 安全 | [哪些端口对家里 Wi-Fi 开放、密钥存在哪](SECURITY.zh_CN.md) |
| 变化 | [更新日志](CHANGELOG.zh_CN.md) |
| 在它上面做东西 | [卡包格式](docs/PACK_FORMAT.zh_CN.md) · [同步协议（别的设备也能用）](docs/SYNC_PROTOCOL.zh_CN.md) |
| 参与开发 | [贡献](CONTRIBUTING.zh_CN.md) · [打包](packaging/README.zh_CN.md) · [Anki 插件](anki-addon/README.zh_CN.md) · [安卓应用](android/README.zh_CN.md) · [同步引擎](kindle-engine/README.zh_CN.md) |

## 许可证

MIT。Copyright (c) 2026 yizhixiaoheigou。KOReader 插件
（`plugin/kindleanki.koplugin/`）、Anki 插件（`anki-addon/`）、安卓应用（`android/`）和同步引擎（`kindle-engine/`）采用
AGPL-3.0-or-later。
第三方代码与商标说明：[THIRD_PARTY_NOTICES.zh_CN.md](THIRD_PARTY_NOTICES.zh_CN.md)。
