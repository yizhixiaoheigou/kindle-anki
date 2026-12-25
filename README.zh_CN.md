<p align="right">
  <strong>简体中文</strong> · <a href="README.md">English</a>
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/readme/hero-zh-dark.png">
    <source media="(prefers-color-scheme: light)" srcset="assets/readme/hero-zh-light.png">
    <img src="assets/readme/hero-zh-light.png" width="100%" alt="Kindle Anki — 在 Kindle 墨水屏上安静刷题，刷完的成绩自动回到你的 Anki">
  </picture>
</p>

<p align="center">
  <a href="https://github.com/yizhixiaoheigou/kindle-anki/actions/workflows/ci.yml"><img src="https://github.com/yizhixiaoheigou/kindle-anki/actions/workflows/ci.yml/badge.svg" alt="Host tests"></a>
  <a href="https://github.com/yizhixiaoheigou/kindle-anki/releases"><img src="https://img.shields.io/github/v/release/yizhixiaoheigou/kindle-anki?style=flat&color=214cb0&labelColor=191917" alt="最新版本"></a>
  <img src="https://img.shields.io/badge/平台-Kindle%20(KOReader)-191917?style=flat&labelColor=57544e" alt="平台：Kindle KOReader">
  <a href="LICENSE"><img src="https://img.shields.io/badge/许可证-MIT%20%2F%20AGPL--3.0-191917?style=flat&labelColor=57544e" alt="许可证：MIT / AGPL-3.0"></a>
</p>

<p align="center">
  <a href="#安装">快速安装</a> ·
  <a href="#把卡片放到-kindle-上">同步与导入</a> ·
  <a href="docs/SETUP_WITH_AI.zh_CN.md">让 AI 帮你装</a> ·
  <a href="docs/USER_GUIDE.zh_CN.md">使用指南</a> ·
  <a href="SECURITY.zh_CN.md">隐私与端口安全</a>
</p>

---

在 Kindle 墨水屏上安静刷你的 Anki 卡片，离线就能用；刷完的成绩按作答日期交回 Anki，手机和电脑接着刷。

它是 [KOReader](https://github.com/koreader/koreader)（越狱 Kindle 上的开源阅读系统）的一个插件。

> **声明：** 本项目**不是**官方 Anki，也不是亚马逊或 KOReader 官方的产品。

<p align="center">
  <img src="assets/readme/showcase-kindle-zh.png" width="100%" alt="Kindle 刷题界面三连展示：今日牌组列表（还剩 84 张）、选择题直接点选作答、判错后标明正确答案与解析并按四档间隔评分">
</p>

## 为什么做 Kindle Anki

- **刷题像做纸质卷子。** 带选项的卡直接变成单选/多选题，点选项立刻判对错、下面看解析；简答、填空、图片、加粗上下标和常见公式也都支持，评错了随时能撤销上一张。
- **和你的 Anki 是同一份进度。** 整套牌组取到 Kindle 上，离线刷一两周都行，排期用你 Anki 里的同款算法（**FSRS** 或 **SM-2**）。下次同步时，Anki 会按你当时的作答日期逐条记账。
- **不用同步也能直接刷。** 手里只有 `.apkg` 文件（Anki 默认新版导出也直接支持），手机扫个码就能传到 Kindle，同样内置 FSRS 排期，重新导出更新卡包时自动保留原有进度。
- **打字的事交给手机。** 导入卡包、对照实时墨水屏预览选字段、管理同步牌组、填写 AI 密钥，全部在手机或电脑浏览器里完成。
- **远离手机也不怕卡壳，不会的题直接问 AI**（可选）——遇到没看懂的题，不用拿手机查资料，直接点屏幕底部的「AI 解析」一键生成讲解，或针对这道题多轮追问；自动带入题干、答案和图片，不用抄题。可选 DeepSeek、通义千问、OpenAI、Claude 等常见服务商或任何兼容接口（需自备密钥），密钥只存在 Kindle 插件设置里，绝不写进卡包。

## 开始前需要什么

- 一台**已经越狱**、装好 **KOReader** 的 Kindle。本项目不提供越狱方法，是否越狱由你自己决定并承担风险。
- 推荐 **KOReader v2026.07 或更新版本**：卡片里直接显示图片、加粗和上下标。更早版本会自动降级为纯文本，图片点「查看图片」按钮查看。
- **家里的 Wi-Fi**（用于同步或手机扫码导入）。没有 Wi-Fi 也能用 USB 线配合离线转换器导入。

界面支持**简体中文**和**英文**，默认跟随你的 KOReader 语言，也可在 **工具 → Kindle Anki → Language / 语言** 随时切换，手机端管理网页会同步切换。

## 安装

1. 从 [Releases](https://github.com/yizhixiaoheigou/kindle-anki/releases) 下载 `kindleanki.koplugin-v<版本>.zip` 并解压。
2. 用 USB 线连上 Kindle，把 `kindleanki.koplugin` 文件夹拷到 Kindle 的 `koreader/plugins/` 目录里。
3. 弹出 Kindle，**完全退出 KOReader 再重新打开**。插件入口在 **工具 → Kindle Anki**。

以后不用再接电脑：在 Kindle 上点 **工具 → Kindle Anki → 更新** 即可检查并安装签名更新。

> [!TIP]
> **不想自己折腾？让 AI 替你装。** 用 USB 线把 Kindle 连上电脑，把 [docs/SETUP_WITH_AI.zh_CN.md](docs/SETUP_WITH_AI.zh_CN.md) 发给任意 AI 助手（豆包、DeepSeek、Claude、ChatGPT 等），附一句话：
>
> 「请严格按照这个文档，帮我把 Kindle Anki 装到我的 Kindle 上。」
>
> 从旧的 `foloanki.koplugin` 升级，请先看 [迁移说明](docs/MIGRATION.zh_CN.md)。

## 把卡片放到 Kindle 上

<p align="center">
  <img src="assets/readme/flow-sync-zh.png" width="100%" alt="卡片经由家里 Wi-Fi 从电脑 Anki、NAS 容器、安卓 AnkiDroid 或 .apkg 导入到 Kindle 的路线示意图">
</p>

### 办法一：和自己的 Anki 同步

按你平时放卡片的设备选一种即可，Kindle 端的操作完全一样：

| 你的卡片平时在 | 需要安装 | 离线能力 |
|---|---|---|
| **电脑上的 Anki**（Mac / Windows / Linux，25.07.5+） | 双击安装 `kindle-anki-sync-v<版本>.ankiaddon` 后重启 Anki | 全牌组离线排期（FSRS / SM-2） |
| **家里一直开着的 NAS** | 用容器跑官方 Anki — [NAS 步骤](docs/ANKI_ON_NAS.zh_CN.md) | 全牌组离线排期（免开电脑） |
| **安卓手机上的 AnkiDroid** | 安装 `Kindle-Anki-Android-v<版本>.apk` — [步骤和限制](docs/ANDROID.zh_CN.md) | 取今天和后两天（建议每天同步） |
| **只有 iPhone** | 用电脑或 NAS 经 AnkiWeb 中转 *（iPhone 版 Anki 不开放接口）* | 经电脑 / NAS 同步全牌组 |
| **不想依赖其他设备（自建服务器 / 直连 AnkiWeb）** | 加装 `kindle-anki-engine-v<版本>.zip`（**非官方，不推荐直连 AnkiWeb**，见下方风险说明） | 全牌组离线排期（风险自担） |

**电脑端快速上手：**

1. 先做备份：在 Anki 里选 **文件 → 导出**，格式选 `.colpkg`。
2. 在 Anki 里点 **工具 → Kindle 同步… → 配对新设备**，记下局域网地址和 6 位配对码。
3. 在 Kindle 上点 **工具 → Kindle Anki → 与 Anki 同步 → 电脑、NAS 或手机上的 Anki**，填入地址和配对码（也可扫码在手机上填），选好牌组即可取卡。

之后随时断网刷题，刷完点一次「立即同步」就会把成绩交回 Anki。详见 [与自己的 Anki 同步](docs/USER_GUIDE.zh_CN.md#5-与自己的-anki-同步)。

<details>
<summary><b>不想依赖电脑、手机或 NAS：让 Kindle 自己同步（非官方，风险自担）</b></summary>

<br>

Kindle 也可以加装 `kindle-anki-engine-v<版本>.zip`（[安装步骤](docs/USER_GUIDE.zh_CN.md#不靠其他设备上的-anki-同步)），用来连接你自己搭的同步服务器，或直接登录 AnkiWeb。

> [!WARNING]
> **AnkiWeb 的[条款](https://ankiweb.net/account/terms)不允许这种直接登录。** 它只允许电脑版 Anki、AnkiMobile、AnkiDroid 和 AnkiUniversal。你的账号可能被停用或注销，该方式也可能随时失效。请务必常做 `.colpkg` 备份，并优先使用上表中的官方客户端中转方案。

</details>

### 办法二：直接导入 `.apkg` 文件（无需同步）

<p align="center">
  <img src="assets/readme/showcase-phone-zh.png" width="100%" alt="Kindle 自带的手机管理网页：左侧扫码导入 .apkg 并实时预览墨水屏效果，右侧管理 Anki 同步状态与牌组">
</p>

1. 在 Kindle 上点 **工具 → Kindle Anki → 导入卡包 → 用手机或电脑浏览器**，屏幕会出现二维码。
2. 手机连同一个家里 Wi-Fi，扫码打开网页，选择 `.apkg` 文件。
3. 选好哪些字段放**正面**、哪些放**背面**，看一眼下方墨水屏预览，点「发送到 Kindle」。

没有 Wi-Fi 时：在电脑浏览器直接双击打开 `Kindle-Anki-converter-v<版本>.html`，本地转成 `.zip` 后用 USB 拷进 Kindle（[步骤见这里](docs/USER_GUIDE.zh_CN.md#2-没有-wi-fi-时在电脑上转换)）。

直接导入的卡包，进度只留在 Kindle 上，不会回到 Anki。想要手机、电脑、Kindle 三端进度统一，请用办法一。

## 用之前要知道

- **卡片限制：** 音频、图片遮挡和依赖脚本运行的卡无法显示，请在 Anki 里刷。公式会转成带上下标的可读字符，表格只显示纯文字。
- **隐私与局域网：** 本项目**没有任何中心服务器**，卡片只在你家的网络里传（Anki 自己和 AnkiWeb 的同步除外）。本地网页和局域网同步不加密，请只在家里 Wi-Fi 使用，不要在公共网络打开。详见 [端口开放与密钥存储说明](SECURITY.zh_CN.md)。
- **插件内更新：** 「检查更新」只在你手动点的时候联网，只下载经过发布密钥签名的文件，不发送任何数据。
- **可选 AI 解析：** 点「AI 解析」时，当前这张卡的文字和图片会直接发给你选的服务商（DeepSeek、通义千问、OpenAI、Claude 等，或任何兼容接口），需使用你自己的密钥。

## 全部文档

| 想做什么 | 看哪份文档 |
|---|---|
| 安装与日常使用 | [使用指南](docs/USER_GUIDE.zh_CN.md) · [让 AI 帮忙安装](docs/SETUP_WITH_AI.zh_CN.md) · [从旧插件迁移](docs/MIGRATION.zh_CN.md) |
| 不开电脑也能同步 | [安卓手机](docs/ANDROID.zh_CN.md) · [NAS 部署](docs/ANKI_ON_NAS.zh_CN.md) |
| 隐私与安全 | [端口开放与密钥存储说明](SECURITY.zh_CN.md) |
| 版本变化 | [更新日志](CHANGELOG.zh_CN.md) |
| 协议与二次开发 | [卡包格式](docs/PACK_FORMAT.zh_CN.md) · [设备同步协议](docs/SYNC_PROTOCOL.zh_CN.md) |
| 参与开发与打包 | [贡献指南](CONTRIBUTING.zh_CN.md) · [打包说明](packaging/README.zh_CN.md) · [Anki 插件](anki-addon/README.zh_CN.md) · [安卓应用](android/README.zh_CN.md) · [同步引擎](kindle-engine/README.zh_CN.md) |

运行测试：

```bash
python3 -m unittest discover -s tests -p 'test_kindle_*.py'
```

## 许可证

MIT。Copyright (c) 2026 yizhixiaoheigou。KOReader 插件（`plugin/kindleanki.koplugin/`）、Anki 插件（`anki-addon/`）、安卓应用（`android/`）和同步引擎（`kindle-engine/`）采用 **AGPL-3.0-or-later** 许可。第三方代码与商标说明见 [THIRD_PARTY_NOTICES.zh_CN.md](THIRD_PARTY_NOTICES.zh_CN.md)。
