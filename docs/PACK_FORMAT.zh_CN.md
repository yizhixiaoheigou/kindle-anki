<p align="right">
  <strong>简体中文</strong> · <a href="PACK_FORMAT.md">English</a>
</p>

# Kindle Anki 卡包格式

写入端发出 `"format": "kindle-anki"` 版本 `1`，文件是 `*.kindle-anki.json`，旁边是
`*.kindle-anki.media/` 和 `*.kindle-anki.zip`。

读取端还接受版本 1 的 `"format": "folo-kindle-anki"` 和 `*.folo-kindle.*`。
文件名后缀和 JSON 的 `format` 互相独立。插件不回写已有卡包 JSON。

`correct_indices` 从 0 起。Anki 打包的选项字段用 `||`；那种字段里的答案是从 1 起的位置，空选项也占一个位置。
选项是图片、而导出文件里没有这张图时，它留在原位，显示为 `（图片缺失）`。

`front` 和 `back` 是纯文本。只有当这一面带图片（`front_images` 或 `back_images`）时，
它的文字才可以为空；插件只检查两者是字符串，所以旧版插件也能加载这种卡。

上下标在文字里就写成不带格式也读得通的样子：`m²`、`10⁻³`、`H₂O`；Unicode 没有对应字符的写成
`f_(ck)`、`x^(a+b)`、`f_y`。可选的 `front_marks`、`back_marks` 说明哪里要带格式：一个
`[起点, 长度, 种类]` 的列表，按字符（Unicode 码点，不是字节）从 0 数起，每面最多 200 条。种类：`"b"`
是 Anki 里突出显示的内容（加粗、下划线、彩色字、底色），`"sup"` / `"sub"` 是上标或下标，范围包含其中的
`^`、`_` 和括号。读取端可以不理会这些标记；插件会丢掉用不了的标记。`options_marks` 对 `options` 起同样作用：
每个选项一个列表，只有 `"sup"` 和 `"sub"`，因为加粗可能泄露答案。

填空（Cloze）笔记每个填空编号变成一张 `short_answer` 卡。正面把当前填空显示为 `[...]`
（有提示时为 `[提示]`），其余填空直接显示原文；背面显示为 `[答案]`，后接「背面额外」字段。
当前填空只有一个答案时，它也写进 `expected_answers`，「输入答案」会拿它比对。

图片放在对应面文字下方，按 90% 宽和 50% 高里更紧的那个缩放。

不要把 API key 写进卡包 JSON。转换器保存时会去掉 `ai.api_key`。可选的 `ai` 块（接口、
模型、系统提示词）保留给其他工具用，Kindle 插件不读它：AI 只用 Kindle 上保存的设置。
带 `ai` 块（哪怕带密钥）的旧包仍能加载。
