<p align="right">
  <strong>简体中文</strong> · <a href="SYNC_PROTOCOL.md">English</a>
</p>

# Kindle Anki 同步协议

设备怎样从用户自己的 Anki 取卡、再把成绩交回去。服务端有两种：
`anki-addon/` 里的插件，装在电脑或 NAS 的 Anki 里；`android/` 里的应用，在手机上和 AnkiDroid 配合。KOReader
插件的 `ankisync.lua` 是其中一个客户端，不需要知道对面是哪一种。协议不限于 Kindle：能发 HTTP 请求、能解析 JSON 的设备都能用。

```
设备  ⇄  官方 Anki 里的插件  ⇄  AnkiWeb  ⇄  手机
设备  ⇄  安卓应用 ⇄ AnkiDroid ⇄  AnkiWeb  ⇄  电脑
   本协议              Anki 自己的同步
```

设备从不连接 AnkiWeb，也接触不到它的账号。（Kindle 还可以运行 `kindle-engine/`：它在 Kindle 内部对插件说同一套协议，
自己去和同步服务器同步，见它的 README。）卡片由 Anki 渲染，每张卡的排期最终也以 Anki 为准。两次同步之间，
设备有两种刷法：

- **只取后几天。** Anki 发来之后几天的卡，以及每个按钮对应的间隔，设备只记住按了哪个按钮。很小的设备也够用，
  手机应用也只能做到这样。
- **整副牌组**（`"full": true`，只有 Anki 插件支持）。Anki 发来每张卡的状态和牌组的选项，设备用和 Anki 一样的
  算法自己排期，离线多久都行。

两种都是把「什么时候、答了什么」交回去。Anki 按日期逐条登记，下次回复里的状态会取代设备自己算的。

## 基本约定

- HTTP/1.1，端口 `8768`，只用于家里局域网。内容为 JSON（UTF-8）；POST 必须带
  `Content-Type: application/json` 和 `Content-Length`，最大 8 MiB。
- 协议版本是 `1`，`/v1/sync` 拒绝其他版本号。
- 除 `/v1/info` 和 `/v1/pair` 外，每个请求都要带 `Authorization: Bearer <token>`。
- 卡片、牌组和成绩的编号超过 32 位。服务端以文本发出，设备也以文本发回。
- 出错时状态码不是 200，内容为 `{"error": "<代码>", "message": "…"}`。按代码处理，message 只用于日志。

| 代码 | 状态码 | 含义 |
|---|---|---|
| `not_paired` | 401 | 不认识这个 token，需要重新配对 |
| `pairing_closed` | 403 | 没有打开配对码、已过期，或已输错 5 次 |
| `wrong_code` | 403 | 配对码不对 |
| `other_profile` | 409 | Anki 打开的是另一个用户，或牌组库被清空、换掉了，成绩要留着 |
| `anki_busy` | 503 | 没有打开用户，或 Anki 没有及时回应 |
| `phone_not_ready` | 503 | 手机：没装 AnkiDroid，或没有允许访问；应用里会说明是哪一种 |
| `protocol` | 400 | 需要更新设备或插件 |
| `bad_request`、`too_large` | 4xx | 请求无法使用 |
| `not_found` | 404 | 没有这个地址或图片（手机应用没有 `/v1/cards`） |
| `failed` | 500 | Anki 里出现意外错误 |
| `full_sync_needed` | 409 | 用户要先在 Anki 里点「同步」并选择保留哪一边；这次什么都没登记，因为选 AnkiWeb 那边会把刚登记的成绩丢掉 |

## 请求

### `GET /v1/info`

`{"app": "kindle-anki-sync", "protocol": 1}`，不需要 token。

### `POST /v1/pair`

`{"code": "123456", "name": "Kindle"}` → `{"token": "…", "protocol": 1}`。

配对码由用户在 Anki 里打开（**工具 → Kindle 同步… → 配对新设备**）：6 位数字，10 分钟内有效，只能用一次。

### `GET /v1/decks`

```json
{"collection": "9f…", "decks": [
  {"id": "1766480000000", "name": "法律::合同", "new": 20, "learn": 1, "review": 35, "total": 812}
]}
```

`collection` 代表当前打开的 Anki 用户，保存下来，每次同步时带上。筛选牌组和空牌组不列出。

### `POST /v1/sync`

```json
{
  "protocol": 1,
  "collection": "9f…",
  "decks": ["1766480000000"],
  "ahead_days": 2,
  "reviews": [
    {"uid": "5e0c…", "card": "1766480000123", "rating": 3,
     "at": "1766490000000", "took": 8200, "base": "1766400000000"}
  ]
}
```

- `decks`：要取的牌组，包含其子牌组。
- `full`：`true` 表示要整副牌组。做不到的服务端会忽略它，所以要看回复里有没有 `all`。
- `ahead_days`：0–7，默认 2，取整副牌组时不起作用。把之后几天的卡也一起发来，设备可以离线几天。
- `reviews`：所有还没有得到答复的成绩，顺序不限。
  - `uid`：设备自己生成，每条成绩唯一。有了它，重发是安全的。
  - `rating`：1 重来，2 困难，3 良好，4 简单。
  - `at`：作答时间，毫秒时间戳，文本。
  - `took`：在这张卡上花的毫秒数。
  - `base`：发来这张卡的那次同步里，该卡的 `base`。
  - `action`：用户以后不想再见到这张卡时，用 `"suspend"` 代替 `rating`。Anki 会暂停这张卡，即使它在别的
    设备上刷过。

服务端先让 Anki 与 AnkiWeb 同步，再登记成绩；登记了成绩就让 Anki 再同步一次，最后才回复。整个过程
可能要一分钟以上，请允许 180 秒没有数据，每条成绩再加 1 秒：每条成绩都单独存盘，慢的 NAS 需要一点时间。

```json
{
  "collection": "9f…",
  "ankiweb": "ok",
  "results": [{"uid": "5e0c…", "result": "applied"}],
  "now": 1766490100,
  "day_end": 1766520000,
  "decks": [{"id": "1766480000000", "name": "法律::合同", "skipped": {"image_occlusion": 2}, "cards": []}]
}
```

`ankiweb`：`ok`；`off`（Anki 没有登录）；`failed`（没联网或被 AnkiWeb 拒绝）；`later`（手机：成绩已在
AnkiDroid 里，等它下次自己同步时再传出去）。这里的 `full_sync_needed` 表示登记完成绩之后 AnkiWeb 才提出整库同步。
这些情况下成绩都已进入 Anki，只是其他设备要晚一点才看到。如果 AnkiWeb 一开始就要求整库同步，整个请求会被拒绝，
返回错误 `full_sync_needed`。

`results` 对每条成绩给出一个结果：

| 结果 | 含义 |
|---|---|
| `applied` | 已登记到 Anki（或已在 Anki 里暂停） |
| `duplicate` | 之前的同步已经登记过；当时没登记成的，再发时得到和当时一样的结果 |
| `reviewed_elsewhere` | 设备取走这张卡之后，它在别的设备上刷过，以那次为准 |
| `missing`、`suspended` | 卡片在 Anki 里已删除或暂停 |
| `invalid` | 内容无法使用 |

以上都是最终结果。**只有 `uid` 出现在 `results` 里的成绩才能删除。** Anki 登记失败的
成绩不会出现在里面。这种情况，以及出错或没收到回复时，都要留着，下次再发。在那之前，即使新取来的牌组里有
这张卡，也不要再显示，否则会算成两次。

`now` 和 `day_end`（Anki 当前学习日的结束时间）是秒级时间戳。

### 只取后几天时的卡片

每个牌组最多 500 张。每次同步都整体替换设备上的那份牌组。`skipped` 按原因统计小屏幕显示不了的卡。

卡片字段与卡包里的卡片相同（[PACK_FORMAT.zh_CN.md](PACK_FORMAT.zh_CN.md)）：`type`（`short_answer` 或
`choice`）、`front`、`back`，以及视情况出现的 `options`、`correct_indices`、`mode`、`expected_answers`、
`front_images`、`back_images`、`front_marks`、`back_marks`。文字是纯文本，不含 HTML。同步另外增加：

- `id`、`base`：交成绩时一起发回。
- `day`：0 是今天，1 起是 `day_end` 之后的第几天。
- `due_at`：处于短间隔学习阶段的卡的到期时间（秒），其他为 0。
- `buttons`：从「重来」到「简单」四项。`secs` 是多少秒后再出现，`label` 是 Anki 自己的文字，之后几天的
  卡为空。只对第一次作答有效。`secs` 不到一天时，设备可以在本轮再出一次；每次作答都要上交，排期由 Anki 决定。

### 整副牌组

带 `"full": true` 时，回复里的牌组是这样：

```json
{
  "id": "1766480000000", "name": "法律::合同", "all": true, "media": "5c1f…",
  "fields": ["id", "v", "kind", "due", "ivl", "s", "d", "ease", "left", "lapses", "seen", "base", "note", "group", "held"],
  "cards": [["1766480000123", "a01b2c3d4e-5f6a7b", 2, 3, 24, 26.4, 5.1, 2.5, 0, 1, 1764300000, "1764300000123", 0, 0, 0]],
  "groups": [{"parent": -1, "deck": "1766480000000", "above": false, "fsrs": true, "…": "…"}],
  "new_ignores_reviews": false, "learn_ahead": 1200, "new_mix": 0
}
```

`cards` 里每张没有暂停的卡占一行，张数不限；`fields` 是各列的名字。以后可能加列，请按名字读。新卡排在最后，
顺序就是 Anki 让它们出场的顺序。

| 字段 | 含义 |
|---|---|
| `id`、`base` | 交成绩时一起发回 |
| `v` | 卡片内容可能变了时，它会变：`-` 前面随笔记变，后面随插件的转换程序变 |
| `kind` | 0 新卡，1 学习中，2 复习，3 重学 |
| `due` | 离今天几天，过期为负数；处于短间隔阶段的卡是秒级时间戳；新卡为 0 |
| `ivl` | 当前间隔，天 |
| `s`、`d` | FSRS 的稳定度和难度，不知道时为 0 |
| `ease` | SM-2 的难易系数，如 2.5 |
| `left` | 还剩几个学习步骤 |
| `lapses` | 忘过几次 |
| `seen` | 上次复习的秒级时间戳 |
| `note` | 数字相同的是同一条笔记的卡 |
| `group` | 在 `groups` 里的序号 |
| `held` | 1：搁置到 `day_end` |

`groups` 是这个牌组和每个子牌组的选项；上级牌组的额度也要算时，还包括上级牌组。`parent` 是同一列表里的序号，
-1 表示没有。`deck` 是牌组编号。`above` 表示这是上级牌组：设备上的几个牌组可能共用它，这时在其中一个里作答，
也要占用它的额度。

- 算法：`fsrs`、`w`（总是 21 个参数，FSRS-6）、`retention`、`short_term`、`short_with_steps`，以及 Anki 在 26.08 改过的两条规则：
  `hard_weakens`（以前：同一天按「困难」会降低稳定度）和 `keeps_interval`（现在：间隔只缩短一点点时保持不变）；SM-2 用
  `ease`、`hard`、`easy`、`factor`、`lapse`、`min_lapse`；两者都用 `max`（天）、`graduate`、`easy_days`。
- 步骤，单位秒：`learn`、`relearn`。
- 难点卡：`leech`、`leech_suspends`。
- 每日额度：`new_limit`、`review_limit`；只管今天的 `new_limit_today`、`review_limit_today`；今天已用掉的
  `new_done`、`review_done`。
- 同一条笔记的卡：`bury_new`、`bury_review`、`bury_learning`。

整副牌组共用：`new_ignores_reviews`（新卡不占复习额度）、`learn_ahead`（没有别的卡时，学习中的卡可以提前多少秒
出现）、`new_mix`（0 和复习混着出，1 在复习之后，2 在复习之前）。

较长的间隔，Anki 会加一点随机，所以结果可能和设备差一两天，以 Anki 的为准。插件的做法在 `fsrs.lua`、
`ankischedule.lua`、`ankideck.lua` 里，用从 Anki 录下的作答结果对照测试。

### `POST /v1/cards`

取整副牌组里卡片的内容。只要新出现的，或 `v` 和设备上不同的；先用到的排前面。笔记改过的卡，新内容到之前不要
显示；只有 `v` 里 `-` 后面不同的，可以照常刷。

`{"protocol": 1, "collection": "9f…", "cards": ["1766480000123"]}`，一次最多 200 个编号 →
`{"cards": [ … ]}`。每项有 `id` 和上面说的卡包字段；小屏幕显示不了的，用 `skip` 写明原因。已删除的卡不会出现。
`images_missing: true` 表示有图片不在 Anki 的媒体文件夹里：卡片要用的图片到了，或者被换成了另一张，
牌组的 `media` 就会变；这时把带 `images_missing` 的卡和有图片的卡再要一次。

### `GET /v1/media/<name>`

Anki 这次启动以来，某张卡里提到过的图片。文件变了名字就会变，可以直接按名字缓存。插件会把图片长边缩到 1200 像素以内。
Anki 重启后，要先同步一次或重新取那张卡，再取图片。

## Anki 怎样处理成绩

- 用 Anki 自己的排期（SM-2 或 FSRS，看用户用哪个）登记，并保留实际作答时间。
- 前几天的成绩从那一天起算，不占用今天的额度。Anki 从 25.07.5 起才记下每张卡上次复习的准确时间，所以插件
  要求这个版本以上。
- 时间在未来，或早于该卡上次复习的，改用同步时的时间。
- 手机上的 AnkiDroid 只接受当前时间，所以成绩都按同步那一刻登记；并且把凌晨 4 点当作一天的结束。
- 插件把每条成绩的 `uid` 记在自己的 `user_files` 里，更新插件时 Anki 会保留这个文件夹。手机应用记在自己的存储里。
