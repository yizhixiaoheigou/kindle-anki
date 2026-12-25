<!-- Text of the GitHub release v0.3.0. Not published yet. -->
# Kindle Anki 0.3.0

在 Kindle 上刷你的 Anki 卡片，评分会回到 Anki。

**新的**

- **和 Anki 同步**：整副牌组取到 Kindle，断网也按你的 FSRS / SM-2 设置排期；再同步时，成绩按作答日期记回 Anki。可以连电脑或 NAS 上的 Anki，也可以连安卓手机上的 AnkiDroid。
- **刷题画面重做**：直接点选项作答，答案页标出对错；评错了可以撤销。
- **卡片更像 Anki**：上下标、加粗、常见公式都能正常显示。
- **AI 解析**：选好服务商、填一次密钥，点一下就讲解这张卡；提问可以用九键拼音打字。
- **在 Kindle 上直接更新**：工具 → Kindle Anki → 更新。

**要下载哪个**

| 文件 | 谁需要 |
|---|---|
| `kindleanki.koplugin-v0.3.0.zip` | 所有人：Kindle 插件 |
| `kindle-anki-sync-v0.1.0.ankiaddon` | 用电脑上的 Anki 同步 |
| `Kindle-Anki-Android-v0.1.0.apk` | 用安卓手机上的 AnkiDroid 同步 |
| `Kindle-Anki-converter-v0.3.0.html` | 没有 Wi-Fi，在电脑上转换卡包 |
| `kindle-anki-engine-v0.3.0.zip` | 连自建同步服务器，或直接登录 AnkiWeb（非官方，账号可能被停用，不推荐） |

`update.json` 是给已装好的插件检查更新用的，不用下载。

**从 0.2.0 升级**：0.2.0 不能自己更新，这一次要手动装：解压后用新的 `kindleanki.koplugin` 文件夹换掉 Kindle 上 `koreader/plugins/` 里的旧文件夹，再重启 KOReader。卡包和进度都会保留。第一次和 Anki 同步之前，请先在 Anki 里导出一份 `.colpkg` 备份。

全部变化见[更新日志](https://github.com/yizhixiaoheigou/kindle-anki/blob/main/CHANGELOG.zh_CN.md)。非官方项目，与 Anki、AnkiDroid、亚马逊、KOReader 均无关联。

---

Study your Anki cards on a Kindle; the ratings go back to Anki.

**New**

- **Sync with Anki**: whole decks on the Kindle, scheduled offline with your FSRS or SM-2 settings. Reviews go back on their own days. Works with Anki on a computer or a NAS, and with AnkiDroid on a phone.
- **New study screens**: tap an option to answer; the answer page marks right and wrong. Ratings can be undone.
- **Cards look as in Anki**: raised and lowered text, bold, and common formulas.
- **AI explain**: choose a service, enter the key once, and one tap explains the card.
- **Updates on the Kindle itself**: Tools → Kindle Anki → Update.

**Which file**

| File | For |
|---|---|
| `kindleanki.koplugin-v0.3.0.zip` | everyone: the Kindle plugin |
| `kindle-anki-sync-v0.1.0.ankiaddon` | syncing with Anki on a computer |
| `Kindle-Anki-Android-v0.1.0.apk` | syncing with AnkiDroid on a phone |
| `Kindle-Anki-converter-v0.3.0.html` | converting packs on a computer without Wi-Fi |
| `kindle-anki-engine-v0.3.0.zip` | a sync server of your own, or a direct AnkiWeb login (unofficial, your account may be suspended, not recommended) |

`update.json` is for installed plugins that look for updates; you do not need it.

**From 0.2.0**: it cannot update itself, so install by hand this once. Unzip, replace the old `kindleanki.koplugin` folder in `koreader/plugins/` on the Kindle, and restart KOReader. Packs and progress stay. Export a `.colpkg` backup in Anki before the first sync.

Everything that changed: [changelog](https://github.com/yizhixiaoheigou/kindle-anki/blob/main/CHANGELOG.md). Unofficial; not affiliated with Anki, AnkiDroid, Amazon, or KOReader.
