<p align="right">
  <a href="THIRD_PARTY_NOTICES.md">English</a> · <strong>简体中文</strong>
</p>

# 第三方声明

本仓库包含来自以下第三方来源的派生代码。相关权利归各自所有者所有。
法律条文以[英文原文](THIRD_PARTY_NOTICES.md)为准。

## FoloToy AI Passport（`tools/anki_importer.py`）

`tools/kindle_apkg.py` 的部分内容派生自 FoloToy AI Passport 项目的
`tools/anki_importer.py`，该项目采用 MIT 许可证（Copyright (c) 2026 FoloToy）。
完整许可条文见[英文原文](THIRD_PARTY_NOTICES.md)。

## 九键键盘的词库

`plugin/kindleanki.koplugin/ninekey/words.txt` 由 [Rime 的 pinyin-simp](https://github.com/rime/rime-pinyin-simp)
词库生成，后者派生自 Android 开源项目的拼音输入法。两者都采用 Apache License 2.0；许可全文和改动说明见
`plugin/kindleanki.koplugin/ninekey/LICENSE.txt`。

## 运行环境

- KOReader 插件（`plugin/kindleanki.koplugin/`）运行于
  [KOReader](https://github.com/koreader/koreader)（AGPL-3.0-or-later）之中。
  插件本身不包含 KOReader 的源代码，并同样采用 AGPL-3.0-or-later 许可
  （见 `plugin/kindleanki.koplugin/LICENSE`）。
- Anki 插件（`anki-addon/`）运行于 [Anki](https://github.com/ankitects/anki)
  （AGPL-3.0-or-later）之中，采用 AGPL-3.0-or-later 许可。`anki-server/` 的容器从官方安装包安装 Anki。
- 安卓应用（`android/`）使用 [AnkiDroid](https://github.com/ankidroid/Anki-Android) 公开的接口，不包含
  它的代码，采用 AGPL-3.0-or-later 许可。`android/gradlew`、`android/gradlew.bat` 和
  `android/gradle/wrapper/` 是 Gradle wrapper（Apache-2.0）。
- `kindle-engine/` 链接 [Anki](https://github.com/ankitects/anki) 的 Rust 库（AGPL-3.0-or-later，编译时原样下载），
  采用 AGPL-3.0-or-later 许可。编译出的程序还包含 `kindle-engine/Cargo.lock` 里列出的库，其中有 SQLite（公有领域）、
  zstd（BSD）、rustls 与 ring（Apache-2.0/ISC/MIT）、QuickJS（MIT）。
- 项目其余代码为 MIT。
- `Anki` 与 `Kindle` 是各自所有者的商标。本项目与 Anki（Ankitects）、AnkiDroid、亚马逊、
  KOReader 项目均无关联、背书或赞助关系。
