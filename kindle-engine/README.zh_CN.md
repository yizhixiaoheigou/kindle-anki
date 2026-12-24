<p align="right">
  <strong>简体中文</strong> · <a href="README.md">English</a>
</p>

# kindle-anki-engine

在 Kindle 上运行的一个程序，让 Kindle 自己同步 Anki 牌组：连用户自己搭的同步服务器，或以非官方的方式连 AnkiWeb。
给电脑和 NAS 上都没有开着 Anki 的人用。安装和使用见
[USER_GUIDE.zh_CN.md](../docs/USER_GUIDE.zh_CN.md#不靠其他设备上的-anki-同步)。

**AnkiWeb 的[条款](https://ankiweb.net/account/terms)只允许 Anki 电脑版、AnkiMobile、AnkiDroid 和 AnkiUniversal
连接。** 插件会先说明这一点，再让用户填账号。这个程序不冒充它们，会如实报上 `kindle-anki (unofficial)`。
如果 AnkiWeb 封掉它，不要想办法绕过。

## 工作方式

```
插件（ankisync.lua）⇄ 127.0.0.1:8769 ⇄ 本程序 ⇄ 同步服务器或 AnkiWeb
```

- 里面是 Anki 官方的 Rust 库，未经修改，版本固定在 `Cargo.toml` 里。和服务器的交换、排期、卡片渲染都是 Anki 自己的代码。
- 它对插件说的是和 Anki 插件一样的协议（[SYNC_PROTOCOL.zh_CN.md](../docs/SYNC_PROTOCOL.zh_CN.md)），总是给整副牌组，
  另外多了 `POST /v1/login`（`server`、`user`、`password`）、`/v1/logout` 和 `/v1/quit`。
- Kindle 的成绩先存在插件那边。同步时先取回其他设备做的，再像 Anki 插件那样按作答日期登记成绩，然后传出去。
  `src/engine.rs` 和 `src/whole.rs` 对应 `engine.py` 和 `wholedeck.py`，要一起改。
- 从不用 Kindle 上的集合覆盖服务器上的。只能留一份时，Kindle 取回服务器那份，再把还没传出去的成绩重新登记。
- 图片只取卡片上要显示的，长边缩到 1200 像素以内，交给插件后就删掉。不取声音，也不上传任何文件。
- 多数 Kindle 以为自己在格林尼治。每天从几点算新的一天，跟用户其他设备记在集合里的时区走。
- 只在插件同步时运行，大约占 20 MB 内存；15 分钟没有请求就自己退出。

它的文件在 `/mnt/us/kindle-anki/ankiweb`：一份集合副本，以及 `ledger.db`，里面有登录钥匙和每条成绩的处理结果。

## 编译和测试

```bash
scripts/build-kindle-engine.sh kindle   # 32 位 ARM，静态链接；在固件 5.16.2 上试过
scripts/build-kindle-engine.sh linux    # 测试用
KINDLE_ANKI_ENGINE=$PWD/dist/kindle-anki-engine-linux \
  python3 -m unittest tests.test_kindle_engine   # 需要 `anki` 包
```

测试用的是本机上 Anki 自带的同步服务器，从不连接 AnkiWeb。

换新版 Anki 时：改 `Cargo.toml` 里的两处 tag，运行 `cargo update -p anki -p anki_proto`，核对 `src/calls.rs` 里的编号
（有测试会查），并检查 `src/whole.rs` 里标着「since 26.08」的两条规则。

许可证：AGPL-3.0-or-later，与 Anki 相同。
