# 新儀表版面規格（`scripts/dash/spec/*.json`）

`python scripts/dash/build_dash.py --spec-only` 把這個資料夾的 JSON 產生成
`media/lua/client/MDAD_DashSpec.lua`（`MDADDash.SPEC`）；`verify_local.py` 檢查兩邊一致。
鍵名以 `_` 開頭的欄位（說明）不輸出。Lua 字串常值只准 ASCII，所以 JSON 的值也只放 ASCII。

## 檔案

| 檔 | 內容 |
|---|---|
| `tones.json` | 色調表：`modern`（gold、ice、teal、violet、mono）、`retro`（amber、green、white、ivory），色值 `#RRGGBB` |
| `a.json`…`e.json` | 現代款版面（本文件） |
| `r1.json`、`r2.json` | 復古款圖集與版面（`retro_bake.py` 產生，格式見那份檔的 `notes`） |

## 現代款

```jsonc
{ "id": "A", "kind": "modern",
  "variants": { "full": { "blocks": [ { "at": "bc", "node": <節點> } ] }, "fold": {...} } }
```

- 版面：`full` 展開、`fold` 收合（只收自駕；V1–V14 全留）。B 另有 `narrow`（畫面寬放不下 `full` 時），E 另有 `drawer`（抽屜收著）。
- `blocks[].at`：`bc` 貼底置中（預設）、`bl` 貼左下、`br` 貼右下。D 款兩塊各一個 block。
- 單位都是設計 px（1 倍、字高 19 的 Small 字）；Lua 乘縮放 S。

### 節點共通欄位

| 欄 | 意思 |
|---|---|
| `k` | 種類，見下 |
| `w`、`h` | 固定寬高；沒寫就照內容 |
| `grow` | 主軸剩餘空間分給它（`flex: 1`） |
| `shrink` | 主軸不夠時可以縮（只有文字支援：縮到放不下就換短字，再放不下就不畫） |
| `ml`／`mt` | 前面多留的間距（row 用 `ml`、col 用 `mt`） |
| `when` | 可見條件：`fuel`、`radio`、`heat`、`trunk`、`door`、`opts`（有 ModOptions）、`cont`、`home`、`blocked`、`drawer`（E 抽屜打開）。`ib` 與 `btn` 的條件由 `v` 自動決定，不必寫 |
| `hot` | 這個節點的矩形要放哪顆熱區（按鈕或 tooltip）；`ib`、`btn`、`seg`、`slider` 自動放，不必寫 |

### 容器

| `k` | 欄 |
|---|---|
| `row` | `gap`、`pad`（一個數或 `[上,右,下,左]`／`[上下,左右]`）、`ai` 交叉軸對齊（`c` 置中，預設；`s` 上、`e` 下、`x` 撐滿）、`jc` 主軸（`s` 靠左，預設；`b` 兩端；`e` 靠右；`c` 置中）、`bg`／`bd` 底色與 1 px 邊框的色 token、`r` 圓角（0／3／6／10／20）、`kids` |
| `col` | 同上，主軸是直的；`ai` 預設 `x`（撐滿寬，同 CSS flex column） |

### 葉節點

| `k` | 欄 | 畫什麼 |
|---|---|---|
| `ring` | `d` 直徑、`src`：`rpm`（中間檔位＋轉速字）或 `spd`（中間時速＋單位，環上畫巡航上限短線） | A 款 270° 圓環 |
| `ib` | `v`、`s`（邊長，預設 28）、`b`（0＝無框透明底） | 方形圖示鈕；狀態、圖示、徽記由 `v` 決定 |
| `ic` | `v`、`s`（預設 20） | 裸圖示（無框）；`v`：`fuel` 油槍（含徽記）、`fside` 加油口方向三角、`cc` 定速、`chain` 接續、`more` 更多 |
| `t` | `src`、`c`（色 token，或 `auto`＝依狀態）、`f`（`s` 預設、`l` 大字、`xl` 特大數字） | 一段文字 |
| `bar` | `src`（`rpm`、`fuel`、`route`）、`w`、`h` | 進度條（軌＝`border`，填＝`text`／依狀態） |
| `seg` | `h`、`px`（每格左右內距） | 速度檔 30／50／70／MAX 四格 |
| `slider` | `w`、`h` | 音量條 |
| `dot` | — | A1 狀態符號（實心圓、空心圓、實心三角、實心方塊） |
| `vsep` | `h`、`w`（預設 1） | 分隔線（`border`） |
| `sp` | `w`／`h` | 空白 |
| `btn` | `v`（`main` 主鈕、`detour` 改道、`more` E 的更多）、`h`、`px` | 文字鈕，配色依狀態 |

`ib` 的 `v`：車況 `eng`、`key`、`bat`、`door`、`lamp`、`radio`、`heat`、`trunk`；自駕 `zombie`、`corpse`、`auto`、`animal`、`speed`、`home`、`vol`、`theme`、`fold`（收合）、`unfold`（展開）。

`t` 的 `src`：`status`、`trip`、`capv`、`time`、`eta`、`gear`（V1 字）、`spd`（時速數字）、`unit`（km/h 或 mph）、`rpmt`（`2400 rpm`；單位走翻譯 `DashRpmUnit`）、`fuelpct`、`ccv`（定速設定值）、`chain`（接續：自動／逐站），以及固定標籤 `lbl:cap`、`lbl:time`、`lbl:eta`、`lbl:gear`、`lbl:veh`（車況）、`lbl:drive`（行車）、`lbl:policy`（策略）、`lbl:more`（更多）。

`hot` 可用的熱區：`gear`、`cc`、`cap`、`status`、`eta`、`chain`（以及 `ib`／`btn`／`seg`／`slider` 自動放的那些）。`spd` 與 `fuel` 沒有對應熱區（`D.zoneOf` 回 nil；原版時速錶、油量錶都沒有 tooltip），`fuel` 只兼可見條件（車有油箱才畫）。

色 token：`bg`、`surface`、`border`、`muted`、`text`、`accent`、`ok`、`warn`、`danger`、`dangerSurface`。
