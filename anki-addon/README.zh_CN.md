<p align="right">
  <strong>简体中文</strong> · <a href="README.md">English</a>
</p>

# Kindle 同步：Anki 插件

在越狱的 Kindle（或别的装了 KOReader 的阅读器）上刷你自己的 Anki 牌组，成绩回到 Anki。

- Kindle 把你选的牌组整副取走，之后没有 Wi-Fi 也能一直刷，排期算法和 Anki 一样。
- 成绩由 Anki 自己的排期（FSRS 或 SM-2）登记，保留实际作答时间，以 Anki 的结果为准。AnkiWeb 同步后，手机上就能看到。
- 支持 Basic、填空和自定义笔记类型，支持图片。不支持声音和图片遮挡。公式用普通字符加上下标显示。
- 插件接触不到你的 AnkiWeb 账号，只回应你配对过的设备，只在家里的 Wi-Fi 里用。

**需要** Anki 25.07.5 或更新版本；Kindle 上要装
<https://github.com/yizhixiaoheigou/kindle-anki> 的插件。电脑和 Kindle 连同一个 Wi-Fi，Kindle 同步时
Anki 要开着。

**设置**

1. 先备份：**文件 → 导出**，格式选 `.colpkg`。
2. 安装插件，重启 Anki。Windows 询问是否允许 Anki 使用网络时，允许「专用网络」，否则 Kindle 连不上。
3. **工具 → Kindle 同步… → 配对新设备**，会显示地址和配对码。
4. 在 Kindle 上：**工具 → Kindle Anki → 与 Anki 同步**，填好这两项，再选牌组。

不要把 8768 端口开放到外网。

这一页也是插件在 AnkiWeb 上的介绍文字。代码在 `kindle_anki_sync/`，`.ankiaddon` 文件由
`packaging/build_anki_addon.py` 生成。AGPL-3.0-or-later。与 Anki、亚马逊、KOReader 没有从属关系。
