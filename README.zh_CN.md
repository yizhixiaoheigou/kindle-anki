<p align="right">
  <strong>简体中文</strong> · <a href="README.md">English</a>
</p>

[![Host tests](https://github.com/yizhixiaoheigou/kindle-anki/actions/workflows/ci.yml/badge.svg)](https://github.com/yizhixiaoheigou/kindle-anki/actions/workflows/ci.yml)

# Kindle Anki

在 Kindle 上刷你的 Anki 卡片，墨水屏、不用联网；刷完的成绩交回 Anki，手机和电脑接着刷。

它是 [KOReader](https://github.com/koreader/koreader)（越狱 Kindle 上的开源阅读系统）的一个插件。

<p align="center">
  <img src="screenshots/zh-choice.png" width="32%" alt="Kindle 上的一道单选题，直接点 A 到 D 中的一个选项作答">
  <img src="screenshots/zh-choice-answer.png" width="32%" alt="答错后标出正确选项和自己选的，下面是解析，四个评分按钮标着下次出现的时间">
  <img src="screenshots/zh-library.png" width="32%" alt="牌组列表：今天还有 84 张，右侧是每个牌组今天的张数">
</p>

- **刷题像做卷子。** 带选项的卡变成选择题，点选项就判对错，下面接着看解析。简答、填空和图片也能刷。
- **和你的 Anki 是同一份进度。** 牌组整个取到 Kindle，离线多久都行，排期用你 Anki 里的算法（FSRS 或 SM-2）。
  再同步时成绩逐条记进 Anki。
- **不用同步也能用。** 手里只有 `.apkg` 文件，用手机扫码就能发到 Kindle，同样按 FSRS 排期。
- **打字的事交给手机。** 导入、选牌组、填密钥，都可以在手机或电脑的浏览器里做。
- **看不懂可以问 AI**（可选，用你自己的接口和密钥）。

**这不是官方 Anki，也不是亚马逊或 KOReader 官方的产品。**

## 需要什么

- 一台**已经越狱**、装好 KOReader 的 Kindle。本项目不提供越狱方法，是否越狱由你自己决定并承担风险。
- 推荐 KOReader v2026.07 或更新版本：卡片里直接显示图片和加粗、上下标。更早的版本只显示纯文本，图片要点
  「查看图片」。
- 家里的 Wi-Fi。没有 Wi-Fi 也能用 USB 线导入。

界面有简体中文和英文，默认跟随 KOReader，也可以在 **工具 → Kindle Anki → Language / 语言** 切换，手机网页也跟着变。

## 安装

1. 从 [Releases](https://github.com/yizhixiaoheigou/kindle-anki/releases) 下载 `kindleanki.koplugin-v<版本>.zip` 并解压。
2. 用 USB 线连上 Kindle，把 `kindleanki.koplugin` 文件夹拷到 Kindle 的 `koreader/plugins/` 里。
3. 弹出 Kindle，**完全退出 KOReader 再打开**。插件在 **工具 → Kindle Anki**。

以后不用再接电脑：在 Kindle 上点 **工具 → Kindle Anki → 更新**。

不想自己动手，就把[这一页](docs/SETUP_WITH_AI.zh_CN.md)发给任意 AI 助手，让它带你装。
从旧的 `foloanki.koplugin` 升级，先看[迁移说明](docs/MIGRATION.zh_CN.md)。

## 把卡片放到 Kindle 上

### 办法一：和自己的 Anki 同步

选一种就行，在 Kindle 上的操作都一样：

| 你的卡片在 | 要装什么 |
|---|---|
| 电脑上的 Anki（Mac、Windows、Linux，25.07.5 或更新版本） | 双击 `kindle-anki-sync-v<版本>.ankiaddon`，重启 Anki |
| 安卓手机上的 AnkiDroid | 装 `Kindle-Anki-Android-v<版本>.apk`，[步骤和限制](docs/ANDROID.zh_CN.md) |
| 一直开着的 NAS | 用容器运行一个 Anki，[步骤](docs/ANKI_ON_NAS.zh_CN.md) |
| 只有 iPhone | 用电脑或 NAS，经 AnkiWeb 中转。iPhone 上的 Anki 不让别的应用接入 |

用电脑时：

1. 先备份：Anki 里 **文件 → 导出**，格式选 `.colpkg`。
2. 在 Anki 里点 **工具 → Kindle 同步… → 配对新设备**，会显示一个地址和配对码。
3. 在 Kindle 上点 **工具 → Kindle Anki → 与 Anki 同步 → 电脑、NAS 或手机上的 Anki**，填地址和配对码，再选牌组。

以后刷完点一次「立即同步」。安卓手机这一种每次只取今天和之后两天的卡，最好每天同步。
[更多说明](docs/USER_GUIDE.zh_CN.md#5-与自己的-anki-同步)

<details>
<summary><b>不想依赖电脑、手机或 NAS：让 Kindle 自己同步（非官方，有风险）</b></summary>

Kindle 也可以连你自己搭的同步服务器，或者直接登录 AnkiWeb。需要从 `kindle-anki-engine-v<版本>.zip` 里多拷一个文件，
[步骤见这里](docs/USER_GUIDE.zh_CN.md#不靠其他设备上的-anki-同步)。

**AnkiWeb 的[条款](https://ankiweb.net/account/terms)不允许这样登录。** 它只允许 Anki 电脑版、AnkiMobile、AnkiDroid 和
AnkiUniversal。你的账号可能被停用或注销，这个功能也可能随时失效。请留好备份，优先用上面表里的方式。

</details>

### 办法二：导入 `.apkg` 文件

<p align="center">
  <img src="screenshots/zh-page-import.png" width="32%" alt="手机网页：选好正面和背面字段，下方是 Kindle 上的预览">
  <img src="screenshots/zh-page-anki.png" width="32%" alt="手机网页：查看同步状态、选牌组、立即同步">
</p>

1. 在 Kindle 上点 **工具 → Kindle Anki → 导入卡包 → 用手机或电脑浏览器**，屏幕上会出现二维码。
2. 手机和 Kindle 连同一个 Wi-Fi，用相机扫码，在网页里选 `.apkg`。
3. 选好哪个字段是正面、哪个是背面，看一眼预览，点「发送到 Kindle」。

没有 Wi-Fi：在电脑上双击 `Kindle-Anki-converter-v<版本>.html`，转换后用 USB 线把 zip 拷进 Kindle，
[步骤见这里](docs/USER_GUIDE.zh_CN.md#2-没有-wi-fi-时在电脑上转换)。

导入的卡包，进度只留在 Kindle，不会回到 Anki。想要两边一致，用办法一。

## 用之前要知道

- 声音、图片遮挡和靠脚本运行的卡不能显示，请在 Anki 里刷。公式换成普通字符显示，表格只显示文字。
- 本项目没有服务器，卡片只在你家的网络里传（Anki 自己和 AnkiWeb 之间的同步除外）。网页和同步的连接没有加密，
  请只在家里的 Wi-Fi 用，不要在公共网络打开。[哪些端口会打开、密钥存在哪](SECURITY.zh_CN.md)
- 「检查更新」只在你点的时候联网，只下载文件，不发送任何内容。
- AI 是可选的。点「AI 解析」时，这张卡的文字和图片会发给你选的服务商（DeepSeek、通义千问、OpenAI、Claude 等，或任何兼容的接口），需要你自己的密钥。

## 全部文档

| 想做什么 | 看哪份 |
|---|---|
| 使用 | [使用指南](docs/USER_GUIDE.zh_CN.md) · [让 AI 帮忙安装](docs/SETUP_WITH_AI.zh_CN.md) · [从旧插件迁移](docs/MIGRATION.zh_CN.md) |
| 不开电脑也能同步 | [安卓手机](docs/ANDROID.zh_CN.md) · [NAS](docs/ANKI_ON_NAS.zh_CN.md) |
| 安全 | [哪些端口对家里 Wi-Fi 开放、密钥存在哪](SECURITY.zh_CN.md) |
| 变化 | [更新日志](CHANGELOG.zh_CN.md) |
| 在它上面做东西 | [卡包格式](docs/PACK_FORMAT.zh_CN.md) · [同步协议（别的设备也能用）](docs/SYNC_PROTOCOL.zh_CN.md) |
| 参与开发 | [贡献](CONTRIBUTING.zh_CN.md) · [打包](packaging/README.zh_CN.md) · [Anki 插件](anki-addon/README.zh_CN.md) · [安卓应用](android/README.zh_CN.md) · [同步引擎](kindle-engine/README.zh_CN.md) |

运行测试：`python3 -m unittest discover -s tests -p 'test_kindle_*.py'`，需要的工具见[贡献](CONTRIBUTING.zh_CN.md)。

## 许可证

MIT。Copyright (c) 2026 yizhixiaoheigou。KOReader 插件
（`plugin/kindleanki.koplugin/`）、Anki 插件（`anki-addon/`）、安卓应用（`android/`）和同步引擎（`kindle-engine/`）采用
AGPL-3.0-or-later。
第三方代码与商标说明：[THIRD_PARTY_NOTICES.zh_CN.md](THIRD_PARTY_NOTICES.zh_CN.md)。
