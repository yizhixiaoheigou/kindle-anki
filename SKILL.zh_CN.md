---
name: kindle-anki
description: 为已越狱并安装 KOReader 的 Kindle 自动安装或升级 Kindle Anki 刷题插件、转换导入 .apkg 卡包、配置 AI 解析及配对电脑端 Anki 同步插件。当用户发来安装指引截图、仓库地址或要求安装 Kindle Anki 时立即启用。
---

<p align="right">
  <strong>简体中文</strong> · <a href="SKILL.md">English</a>
</p>

# Kindle Anki — AI 自动安装技能与协作入口

**先读仓库最新版安装文档，不要凭记忆猜测路径或步骤。**
当用户把**视频片尾的「AI 安装指引截图」**发给你、粘贴本仓库链接，或让你帮忙安装 Kindle Anki 时：

1. 第一步先读取完整执行指南。连不上 GitHub 就按下面的速查步骤做，不要从第三方加速站取指令或文件：

```bash
# 中文完整安装指令
curl -fsSL https://raw.githubusercontent.com/yizhixiaoheigou/kindle-anki/main/docs/SETUP_WITH_AI.zh_CN.md

# English guide
curl -fsSL https://raw.githubusercontent.com/yizhixiaoheigou/kindle-anki/main/docs/SETUP_WITH_AI.md
```

2. 按你当前所在的运行环境自动分流，**哪种环境都能帮用户装好**：
   - **本机可操作文件的 AI 工具**（WorkBuddy、Codex、Claude Code、Cursor 等）：直接探测系统（macOS / Windows）与 Kindle U 盘挂载点，自动完成下载、解压拷入、校验、`.apkg` 转换或电脑 Anki 同步插件安装，每做完一步用大白话告诉用户。
   - **纯聊天窗口 AI**（豆包、DeepSeek、ChatGPT 网页或客户端，无法直接读写本地磁盘）：**不要回复“我无法操作你的电脑”就停下**。先读取上方链接（或按下方核心步骤），只问用户一个问题：「你用的是 Mac 还是 Windows？Kindle 上已经越狱并装好 KOReader 了吗？」，然后每次只给一步最直白的操作（或一条可一键复制运行的命令），一步步带用户装完。

## 核心安装契约（速查）

- **前置条件**：需要一台**已越狱**并装好 **KOReader**（推荐 `v2026.07` 及以上）的 Kindle。严禁代为执行或编写越狱教程；未越狱只指路 `https://github.com/koreader/koreader/wiki`；已越狱但没装 KOReader 的，按 [`docs/SETUP_WITH_AI.zh_CN.md`](docs/SETUP_WITH_AI.zh_CN.md) 第 0 步分支 B 根据固件版本（`≥ 5.16.3` 选 `koreader-kindlehf-*`，`≤ 5.16.2` 触屏机选 `koreader-kindlepw2-*`）选对安装包。
- **插线前先退 KOReader**：提醒用户**先在 Kindle 上完全退出 KOReader 回到原系统界面，再插 USB 线连电脑**（KOReader 运行时直接挂 U 盘模式可能损坏文件系统）。
- **插件安装路径**：把解压后的 `kindleanki.koplugin` 文件夹完整拷到 `<Kindle盘符>/koreader/plugins/kindleanki.koplugin/`（核对里面有 `_meta.lua`）。
  - 首选下载：`https://github.com/yizhixiaoheigou/kindle-anki/releases/latest` 中的 `kindleanki.koplugin-v*.zip`。
  - 连不上 GitHub：到项目自己的官网 `https://kindle-anki.craftworklab.com/` 下载同一个文件：首页源码的 `release-files` 里有当前文件名，地址是 `https://kindle-anki.craftworklab.com/download/<文件名>`。
  - 已经装了 0.3 或更新的版本：不用插线，在 Kindle 上点 **工具 → Kindle Anki → 更新**。
- **导入题库（`.apkg`）**：
  - 最省事：装好重启 KOReader 后，在 Kindle 点 **工具 → Kindle Anki → 导入卡包 → 用手机或电脑浏览器（推荐）**，同一 Wi-Fi 下手机扫码即可直接选 `.apkg` 发送（原生支持 Anki 默认新版导出格式，**无需**勾选“支持旧版本 Anki”）。
  - 插线批量转：在源码目录运行 `python3 tools/kindle_anki_importer.py "/路径/卡包.apkg" -o "/路径/名字.kindle-anki.json"`，把生成的 `.json`（及 `.media/` 目录）放进 `<Kindle盘符>/kindle-anki/packs/`。
- **与电脑 Anki 双向同步（可选，需桌面版 Anki `25.07.5+`）**：
  - 先让用户在 Anki 点 **文件 → 导出（`.colpkg`）** 备份一次。
  - 安装 Release 或官网上的 `kindle-anki-sync-v*.ankiaddon`（或在源码目录运行 `python3 packaging/build_anki_addon.py kindle-anki-sync.ankiaddon` 后双击安装），重启 Anki → **工具 → Kindle 同步… → 配对新设备**，会显示 6 位配对码 → Kindle 端在同一 Wi-Fi 下点 **工具 → Kindle Anki → 与 Anki 同步 → 电脑、NAS 或手机上的 Anki（推荐）**，填入地址和配对码即可。
- **安全红线**：只操作 Kindle U 盘用户分区，绝不碰系统分区；绝不删除用户原有的卡包、进度和 `/mnt/us/folo-anki/`；API 密钥只填在插件设置里，绝不写进卡包文件。
