<p align="right">
  <strong>简体中文</strong> · <a href="CONTRIBUTING.md">English</a>
</p>

# 贡献

本仓库有：KOReader 插件、两个结果必须一致的转换器（Python 和 JavaScript）、Anki 插件、给 NAS 用的容器、
安卓应用，以及 Kindle 上的同步引擎。各部分怎么配合、怎么编译见 [CLAUDE.zh_CN.md](CLAUDE.zh_CN.md)，
规矩见 [AGENTS.zh_CN.md](AGENTS.zh_CN.md)。

## 检查

```bash
python3 -m unittest discover -s tests -p 'test_kindle_*.py'
```

请用带 Tcl/Tk 的 Python——UI 测试在顶层 import `tkinter`。
插件测试需要带 luasocket 的 `lua`，浏览器转换器测试需要 `node`，缺了会静默跳过。加上
`KINDLE_ANKI_REQUIRE_TOOLS=1` 运行可让缺工具直接失败，CI 就是这么跑的。

想在 Kindle 上试改动：`scripts/kindle-deploy.sh <Kindle IP>` 通过 KOReader 的 SSH 服务装插件
并重启 KOReader；加 `--crash-log` 可查看 KOReader 崩溃日志末尾。首次配置方法写在脚本开头。

Anki 插件的测试需要 `anki` 包，没有就跳过，CI 里也是。安卓应用和同步引擎各有自己的检查：
[android/README.zh_CN.md](android/README.zh_CN.md)、[kindle-engine/README.zh_CN.md](kindle-engine/README.zh_CN.md)。

不要加入 `tools/anki_importer.py` 或 `tools/folo_*.py`。

## Pull request

标题：`<type>(<scope>): …`，scope 如 `plugin`、`converter`、`sync`、`anki-addon`、`anki-server`、`android`、
`engine`、`docs`、`ci`。

文档：英文 `.md` 配简体中文 `.zh_CN.md`。

不要提交 API key、`.apkg` 卡包或私人卡包 JSON。
