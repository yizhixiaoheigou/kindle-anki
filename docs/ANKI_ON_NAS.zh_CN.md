<p align="right">
  <strong>简体中文</strong> · <a href="ANKI_ON_NAS.md">English</a>
</p>

# 让 Anki 一直开着

Kindle 是和你自己的 Anki 同步，所以家里得有一个 Anki 开着。电脑经常关机的话，可以交给
NAS 或别的常开机器。`anki-server/` 会做出一个容器，里面是官方 Anki 加我们的同步插件。
需要带 Compose 的 Docker、约 2 GB 硬盘和 600 MB 内存。Intel、AMD 和 64 位 ARM 处理器都行。

电脑和手机上的 Anki 照旧用，大家在 AnkiWeb 上会合：

```
Kindle ⇄ NAS 上的 Anki ⇄ AnkiWeb ⇄ 手机、电脑
```

## 安装

1. 在电脑的 Anki 里点一次「同步」，再留一份备份：**文件 → 导出**，格式选 `.colpkg`。
2. 把本项目拷到 NAS 自己的硬盘上。在 `anki-server/compose.yaml` 的 `KINDLE_ANKI_ADDRESS`
   填 NAS 的地址。如果在 NAS 上运行 `id` 看到的 uid、gid 不是 1000，把 `user` 改成对应数字。
3. 在 `anki-server/` 里运行：

   ```bash
   mkdir -p data && docker compose up -d --build
   ```

4. 用 VNC 工具打开 Anki 的窗口，地址是 `<NAS 地址>:5907`。Mac 上：访达 → **前往 →
   连接服务器** → `vnc://<NAS 地址>:5907`。密码在 `anki-server/data/screen-password.txt` 里。
5. 在这个窗口里先选语言，再点「同步」，登录 AnkiWeb。你是直接登录 Anki 本身，我们的插件
   看不到密码。Anki 会提示本地集合为空、是否从 AnkiWeb 下载，点**是**。如果它让你选保留
   哪一边，选**下载**；选「上传」会用这个空的牌组库覆盖你的卡。
6. 看到自己的牌组后：**工具 → Kindle 同步… → 配对新设备**，再到 Kindle 上填地址和配对码
   （**工具 → Kindle Anki → 与 Anki 同步**）。

之后就用不到这个窗口了。Kindle 每次同步，Anki 都会先和 AnkiWeb 同步一次，结束时再同步
一次。如果 Kindle 提示 Anki 需要完整同步，打开这个窗口去选。

## 注意

- **8768 端口被占用**（报错 `port is already allocated`）：把 `compose.yaml` 里的端口改成
  `"8778:8768"`，地址后面也带上新端口，例如 `KINDLE_ANKI_ADDRESS: "192.168.1.20:8778"`。
  Kindle 上也照这样填。
- **下载很慢或卡住：** 把 `compose.yaml` 里 `args` 那三行前面的 `# ` 去掉，再运行一次。
  组件会改从清华大学镜像站下载。
- **只在家里的网络用。** 不要把 8768、5907 端口开放到外网。VNC 没有加密；装好以后可以删掉
  `compose.yaml` 里 `5907` 那一行，再运行一次 `docker compose up -d`。
- **`anki-server/data/`** 里有牌组库、Anki 的自动备份、AnkiWeb 登录状态和已配对的设备。
  不要外传，也不要用另一个 Anki 去打开它。要拷贝它，先运行 `docker compose stop`。
- **更新：** 换上新的项目文件，保留 `data/`，再运行 `docker compose up -d --build`。插件会
  换成新的，已配对的设备不受影响。
- **Anki 的版本**写死在 `Dockerfile` 里（`ANKI_VERSION`），不会自己变成新版本。
- **关掉 Anki 窗口**后，几秒内会自动重新打开。
- 看日志：`docker compose logs --tail 50`。
