<p align="right">
  <strong>简体中文</strong> · <a href="ANDROID.md">English</a>
</p>

# 用安卓手机同步

卡片都在手机的 AnkiDroid 里？那 Kindle 可以直接和手机同步。不用开电脑，也不需要 AnkiWeb 账号。

```
Kindle ⇄ 手机上的 Kindle Anki ⇄ AnkiDroid ⇄ AnkiWeb ⇄ 其他设备
```

这个应用很小，自己不显示卡片，只做两件事：把 AnkiDroid 里的卡交给 Kindle，再把 Kindle 上的成绩记进
AnkiDroid。每张卡什么时候再出现，由 AnkiDroid 安排。每次同步取今天和之后两天的卡；想把整副牌组带走、长时间
离线刷，要用电脑或 NAS 上的插件。

需要安卓 7 或更新的系统、[AnkiDroid](https://ankidroid.org/) 2.25 或更新的版本，手机和 Kindle 连同一个
家里的 Wi-Fi。iPhone 不行：iPhone 上的 Anki 不允许别的应用读卡片或登记成绩，请改用
[电脑](USER_GUIDE.zh_CN.md#5-与自己的-anki-同步)或 [NAS](ANKI_ON_NAS.zh_CN.md)。

## 设置一次

1. 先备份：AnkiDroid 菜单 → **导出牌组/集合**。
2. 安装 `Kindle-Anki-Android-v<版本>.apk`，打开，允许它访问 AnkiDroid。
3. 打开「允许 Kindle 同步」，点「配对新设备」，会显示 6 位配对码。
4. 在 Kindle 上：**工具 → Kindle Anki → 与 Anki 同步**，填手机上显示的地址和配对码，再选牌组。
5. 卡片里有图片？AnkiDroid 不把图片交给别的应用，所以带图片的卡一开始会跳过。如果手机里有名叫
   `AnkiDroid` 的文件夹，点「选择 AnkiDroid 文件夹」选中它就行。从 Google Play 装的 AnkiDroid 把文件
   放在系统隐藏的位置，那这些卡只能在手机上刷。

## 每天

- 在 Kindle 上刷，有没有 Wi-Fi 都行；回家后点「立即同步」。手机上的应用不用打开。
- AnkiDroid 马上就是最新的。电脑或别的手机要等 AnkiDroid 也同步一次：在 AnkiDroid 里开了自动同步的话，
  打开它时会自己同步；也可以点 Kindle 同步后手机上弹出的通知。
- 在电脑上刷过卡的话，先让 AnkiDroid 同步一次，再同步 Kindle，这样手机才知道哪些已经刷过。

## 遇到问题

- **Kindle 连不上手机。** 打开一次应用；有些手机会关掉后台应用。想避免的话，把它的电池用量设成
  「无限制」，有「自启动」开关的手机也把它打开。
- **地址变了。** 和应用里显示的地址核对。在 Kindle 上：**与 Anki 同步 → 更改地址或重新连接**，配对码留空。
- **提示「AnkiDroid 没有回应」。** 打开手机上的应用，它会说明缺什么。

## 还要知道

- 前几天刷的成绩，会算成同步当天刷的：AnkiDroid 不接受别的日期。用电脑或 NAS 同步则按实际日期记。
- 应用按 Anki 的默认设置，把凌晨 4 点当作新一天的开始。
- 应用只和 AnkiDroid 打交道，不联系任何别的地方。只有配对过的 Kindle 能用，而且只在家里的网络里；见
  [SECURITY.zh_CN.md](../SECURITY.zh_CN.md)。
- 要在手机和电脑之间换着同步，先让 Kindle 把成绩交完。

自己编译：[android/README.zh_CN.md](../android/README.zh_CN.md)。

与 AnkiDroid、Anki 没有从属关系。
