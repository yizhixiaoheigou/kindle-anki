<p align="right">
  <strong>简体中文</strong> · <a href="AGENTS.md">English</a>
</p>

# Kindle Anki — agent 说明

独立的 KOReader 插件、`.apkg` 转换器、Anki 同步插件、安卓应用，以及 Kindle 上的同步引擎。不是 Anki 官方产品。这里没有 ESP32 固件：它在未公开的分支 `esp32-firmware` 上，所有者决定之后才会进 `main`。

## 产品边界

- 浏览器（手机/电脑）或桌面电脑转 `.apkg`。插件不解包 Anki 文件，只接收转换好的卡包。
- 导入的卡包，进度只留在 Kindle。
- 和 Anki 同步默认经过官方 Anki 或 AnkiDroid：我们的插件（`anki-addon/`）装在 Anki 里，我们的应用
  （`android/`）走 AnkiDroid 公开的接口。两者都在局域网（`:8768`）给配对过的设备发卡，并用 Anki 自己的
  调度算法登记成绩。与 AnkiWeb 的通信由 Anki 和 AnkiDroid 自己完成。
- 所有者 2026-12-24 的决定：Kindle 也可以自己登录 AnkiWeb，或登录用户自建的同步服务器。AnkiWeb 的条款只允许
  Anki、AnkiMobile、AnkiDroid、AnkiUniversal，所以：
  - 它始终是第二选择，标明「非官方」，并且在要求填账号密码之前说明账号可能面临的风险；
  - 只由 `kindle-engine/` 来做，用未经修改的 Anki 官方内核，并如实表明自己是谁；不冒充官方客户端，不绕过封锁；
  - 从不用整个本地集合覆盖服务器上的，也从不保存密码；
  - 测试只用本机上 Anki 自带的同步服务器，不碰 AnkiWeb。
- 两次同步之间，Kindle 用 Anki 的算法和选项给同步来的牌组排期，再把「什么时候、答了什么」交回去。Anki 按日期
  登记，以 Anki 的结果为准。
- 设备协议（`docs/SYNC_PROTOCOL.md`）不限于 Kindle。卡片渲染放在 Anki 这一侧，不用设备自己排期的那种方式也要保留，
  小设备才能接入。
- 不要把 API key 写进卡包 JSON。密钥只放 KOReader 插件设置。
- 局域网卡包服务器（`:8766`）和 Kindle 端浏览器页面（`:8767`）只用于家里 Wi-Fi。在那里传卡包不需要密码；AI 设置
  和一切与 Anki 同步有关的操作都要 4 位配对码。
- 双读旧路径 `/mnt/us/folo-anki/` 和 `foloanki.koplugin`。不要自动删除。不要回写已有卡包 JSON。

## 验证

```bash
python3 -m unittest discover -s tests -p 'test_kindle_*.py'
```

不要加入 `tools/anki_importer.py` 或 `tools/folo_*.py`。

## 文档

英文 `.md` 配简体中文 `.zh_CN.md`，两边对齐。
例外：`docs/HANDOFF.md`（唯一的当前交接）和 `docs/PROJECT_HISTORY.md`（里程碑历程）只写英文，
避免出现第二份"当前状态"。开工前先读交接。

## 红线

未经仓库所有者批准，不要 `git push`、不要新建公开 GitHub 仓、不要发布 Release、不要删用户数据。
