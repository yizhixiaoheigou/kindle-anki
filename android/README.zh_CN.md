<p align="right">
  <strong>简体中文</strong> · <a href="README.md">English</a>
</p>

# Kindle Anki 安卓版

用手机里的 AnkiDroid 提供[同步协议](../docs/SYNC_PROTOCOL.zh_CN.md)的服务。使用说明见
[docs/ANDROID.zh_CN.md](../docs/ANDROID.zh_CN.md)。

纯 Java 和安卓自带的控件，没有第三方库。AGPL-3.0-or-later。

## 编译

需要 JDK 17 或更新版本，以及带 platform 36 的 Android SDK（`ANDROID_HOME`）。

```bash
cd android
./gradlew testDebugUnitTest lintDebug assembleDebug
```

设置了下面的变量，正式版会签名，否则不签名：`KINDLE_ANKI_KEYSTORE`（文件）、
`KINDLE_ANKI_KEYSTORE_PASSWORD`；名称或密码不同时再加 `KINDLE_ANKI_KEY_ALIAS`（默认 `kindle-anki`）和
`KINDLE_ANKI_KEY_PASSWORD`。安卓只接受同一把密钥签名的更新：密钥不能丢，也不能提交进仓库。

```bash
./gradlew assembleRelease
```

## 文件

- `AnkiDroid.java`：AnkiDroid 给其他应用的接口，只有这个文件知道其中的名称。其余代码只看 `Anki.java`，
  测试用假的实现。
- `Sync.java`：一次同步，对应 Anki 插件的 `engine.py`。`Buttons.java` 算卡片多久后回来，`Ledger.java`
  记录登记过的成绩。
- `SyncServer.java`、`Devices.java`：8768 端口的 HTTP 服务和配对。
- `CardConverter.java`、`assets/cards.js`：用浏览器转换器的代码把卡片变成 Kindle 卡片（编译时从
  `plugin/kindleanki.koplugin/web/` 复制 `convert.js`），在不显示的 WebView 里运行。
- `Pictures.java`：从用户选的文件夹读图片。
- `SyncService.java`：让服务一直开着；`MainActivity.java`：界面。

## AnkiDroid 不提供的

读源码并实测得到（2.25.3）：

- 成绩只能按当前时间登记，不能指定别的时间。
- 它准备好学习队列时，只接受队首那张卡的成绩，其他的会拒绝，却仍然报告成功，还会在手机上弹出它的错误反馈窗口。
  所以 `AnkiDroid.answer` 每次都先让它丢掉那个队列，`Sync` 再逐条核对。
- 搜索多个牌组要加括号：`(did:1,2) is:new`。
- 图片只能添加，不能读取。
- 只有打开它才能让它同步。
