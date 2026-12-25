<p align="right">
  <strong>简体中文</strong> · <a href="README.md">English</a>
</p>

# 打包

只在本机做。没有另行批准不要上传 Release zip。

## 主机测试

```bash
python3 -m unittest discover -s tests -p 'test_kindle_*.py'
```

## 构建环境

`tools/` 里的转换器和网页服务运行时只用标准库；下面的 venv 只为 PyInstaller
构建而设。

```bash
python3 -m venv .venv && .venv/bin/pip install -r requirements-dev.txt
```

universal2 构建还需要一个 x86_64 CPython 的 venv（任意 x86_64 Python 3.12，
比如在 `arch -x86_64` 下建，或用 uv 装）：

```bash
python3 -m venv .venv-x86_64 && .venv-x86_64/bin/pip install -r requirements-dev.txt
```

## macOS .app 和 Windows onedir（不再发布）

从 0.2.0 起 Release 改发离线转换网页（见下）。下面这两种 Python Tk 应用的构建仍可本地使用。

### macOS .app（universal2）

未签名。门禁：右键 → 打开。Apple Silicon 和 Intel 都能用。

```bash
.venv/bin/pyinstaller --noconfirm --clean --distpath dist/arm64 --workpath build/arm64 packaging/kindleanki.spec
arch -x86_64 .venv-x86_64/bin/pyinstaller --noconfirm --clean --distpath dist/x86_64 --workpath build/x86_64 packaging/kindleanki.spec
.venv/bin/python packaging/merge_universal_app.py \
  "dist/arm64/Kindle Anki Import.app" \
  "dist/x86_64/Kindle Anki Import.app" \
  "dist/Kindle Anki Import.app"
```

产物：`dist/Kindle Anki Import.app`（不弹终端）。图标：`python3
packaging/make_dock_icon.py`（需要 Pillow）重写
`packaging/Kindle-Anki-Import.icns` 和 Windows 用的
`packaging/Kindle-Anki-Import.ico`。

### Windows onedir

在一台装好 Python 3（带 Tcl/Tk）的 Windows 电脑上，把本项目拷过去，运行：

```bat
packaging\build_windows.bat
```

脚本会建 `.venv-windows`、装 PyInstaller，产出
`dist\Kindle-Anki-Import\Kindle-Anki-Import.exe`（窗口程序，不弹控制台）。
未签名：SmartScreen 可能要点「更多信息 → 仍要运行」。
`desktop/Kindle-Anki-Import.bat` 会优先找 `dist\Kindle-Anki-Import`。

## Release 文件

```bash
./packaging/make_release_zips.sh 0.3.1
```

写到 `dist/release/`：

- `kindleanki.koplugin-v<版本>.zip`：插件，包含 Lua 文件和 `web/`（浏览器导入页）；缺了 `web/`
  脚本会报错退出。
- `kindle-anki-engine-v<版本>.zip`：不靠别的 Anki 也能同步的那个程序。要先用
  `scripts/build-kindle-engine.sh kindle` 把它编译到 `dist/`，才会打包。
- `Kindle-Anki-converter-v<版本>.html`：电脑转换器，由 `packaging/build_standalone_html.py`
  生成。它就是 `web/index.html` 把几个脚本内联进去、再设上 `KINDLE_ANKI_STANDALONE`，所以只转换
  和下载，不调用任何 Kindle 接口。在新版 Chrome、Edge、Safari、Firefox 里用 `file://` 打开即可
  （需要 `DecompressionStream`）。
- `kindle-anki-sync-v<版本>.ankiaddon`：Anki 插件，由 `packaging/build_anki_addon.py` 生成，会把 `tools/`
  里转换器的卡片规则一起打包成 `vendor/`。版本号取自 `anki-addon/kindle_anki_sync/manifest.json`。
- `Kindle-Anki-Android-v<版本>.apk`：安卓应用。只有用 `KINDLE_ANKI_KEYSTORE` 指定了签名密钥才会生成，见
  [android/README.zh_CN.md](../android/README.zh_CN.md)。

脚本最后列出的是这一次写出的文件。以前留下的同版本程序包或安卓应用会先删掉，不会再混进来。

## 签名：在 Kindle 上更新

装好的插件只接受发布密钥签过名的文件。密钥只做一次，放在仓库外面：

```bash
python3 packaging/sign_release.py new-key <仓库外的文件>
```

私钥写进这个文件，公钥写进 `plugin/kindleanki.koplugin/updatekey.lua` 并提交。**私钥要在两个安全的地方各存一份。**
丢了它，已经装好的插件再也不能在线更新，所有人都得重新手动装；被人偷走，对方就能给所有人装任何东西。

每次发布：

1. 在 `_meta.lua` 里改版本号，在 `packaging/update-notes.json` 里用中英文写好这一版有什么新东西；两边版本对不上，
   脚本会停下。顺便确认 `sign_release.py` 里的加速节点还能用。
2. `KINDLE_ANKI_RELEASE_KEY=<文件> ./packaging/make_release_zips.sh <版本>`：给 zip 签名（里面多一个 `release.json`），
   并写出 `update.json`。
3. 把 `dist/release/` 里的全部文件（包括 `update.json`）传到 GitHub 的 Release，标签是 `v<版本>`，设为最新版。
4. 把同样的文件连同官网一起发布，见下。

## 官网

`site/` 就是官网：纯静态页面，不用构建，中英文都有。改了插件的 `web/`、`assets/brand/` 或 `screenshots/` 之后，用
`python3 scripts/build-site.py` 同步进去。发布的安装包不进 Git，用下面的命令和页面拼到一起：

```bash
python3 scripts/assemble-site.py <版本>    # dist/release/ 加 site/ → dist/site/
(cd packaging/website && npx wrangler pages deploy --branch main)   # 正式上线，先问项目主人
python3 scripts/assemble-site.py --check https://kindle-anki.craftworklab.com
```

安装包放在 `download/`。页面给其中每个文件显示下载按钮、版本和大小；没有发布文件时只链接到 GitHub。装好的插件也到
这里找新版（`updater.lua` 里的 `Updater.SITE`）：先取 `update.json`，再取它写明的 zip。所以文件名不能改，
`update.json` 不能缓存（`site/_headers`），文件不存在时要返回 404（`site/404.html`；没有它，Pages 会返回首页）。

`site/_headers` 里的 `no-transform` 不让 Cloudflare 往首页以外的地方加它的访问统计代码，尤其是离线转换器。`--check` 会逐项核对。Pages 单个文件上限 25 MiB，我们最大的是同步引擎的 zip，8 MB。没有官网时，更新从 GitHub 取。

Pages 项目叫 `kindle-anki`，在项目主人的账号下；`wrangler` 在 Mac 上已登录。子域名在 Cloudflare 上这个项目的
「自定义域」里设置。

**有多少人用。** `site/_worker.js` 记录下载按钮被点的次数和 Kindle 来查更新的次数，只存日期、名称和次数，不存是谁。
只有 `site/_routes.json` 里的两个地址经过它。在项目主人的 Mac 上运行 `python3 scripts/site-counts.py`，会连同 GitHub 的
下载次数一起列出来；访问量在 Cloudflare 后台的「Web Analytics」里看。数字存在 `packaging/website/wrangler.toml` 写明的
D1 数据库里，只需建一次：`npx wrangler d1 create kindle-anki-counts`，再到那个文件夹里运行
`npx wrangler d1 execute kindle-anki-counts --remote --file counts.sql`。页脚和 `SECURITY.zh_CN.md` 写明了统计什么，
要改就一起改。

## NAS 用的容器镜像

`anki-server/compose.yaml` 里写的是 `ghcr.io/yizhixiaoheigou/kindle-anki-server`。镜像发布之前，Compose 会在 NAS
上现场构建。要发布同时支持 Intel/AMD 和 ARM 的镜像，在仓库根目录用 Docker Buildx 执行：

```bash
docker buildx build --platform linux/amd64,linux/arm64 -f anki-server/Dockerfile \
  -t ghcr.io/yizhixiaoheigou/kindle-anki-server:latest --push .
```
